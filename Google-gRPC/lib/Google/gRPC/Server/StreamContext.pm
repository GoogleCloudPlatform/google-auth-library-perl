package Google::gRPC::Server::StreamContext;

use strict;
use warnings;
use Carp qw(croak);

# Import _percent_encode from Server for trailer encoding
BEGIN {
    require Google::gRPC::Server;
}

# StreamContext - Server-side streaming context object
# Provides clean API for streaming handlers in server-side RPCs

use Moo;

has 'session' => (
    is       => 'ro',
    required => 1,
);

has 'stream_id' => (
    is       => 'ro',
    required => 1,
);

has 'max_queue_size' => (
    is      => 'ro',
    default => sub { 100 },
);

has '_closed' => (
    is      => 'rw',
    default => sub { 0 },
);

has '_recv_queue' => (
    is      => 'rw',
    default => sub { [] },
);

has '_recv_queue_size' => (
    is      => 'rw',
    default => sub { 0 },
);

has '_deadline' => (
    is      => 'ro',
    default => sub { time() + 30 },  # Default 30 second timeout
);

has '_data_callback_added' => (
    is      => 'rw',
    default => sub { 0 },
);

has '_recv_buf' => (
    is      => 'rw',
    default => sub { '' },
);

has '_frame_queue' => (
    is      => 'rw',
    default => sub { [] },
);

has '_headers_sent' => (
    is      => 'rw',
    default => sub { 0 },
);

sub is_closed { $_[0]->_closed }

sub enqueue_bytes {
    my ($self, $chunk) = @_;
    return unless defined $chunk && length($chunk) > 0;

    my $buf = $self->_recv_buf . $chunk;
    if (length($buf) + $self->_recv_queue_size >= $self->max_queue_size * 1024) {
        croak 'Queue full (max_queue_size=' . $self->max_queue_size . ' KB): receiver is too slow';
    }

    my @frames;
    eval {
        @frames = Google::gRPC::Framing::unpack_frame(\$buf);
    };
    if ($@) {
        croak "Failed to unpack gRPC frame: $@";
    }

    for my $frame (@frames) {
        if ($frame->{compressed}) {
            croak 'Compressed messages not supported';
        }
        push @{ $self->_frame_queue }, $frame->{payload};
    }

    $self->_recv_buf($buf);
    return scalar(@frames);
}

# Set up the data callback for streaming
sub _setup_data_callback {
    my ($self) = @_;
    return if $self->_data_callback_added;

    my $session = $self->session;
    my $stream_id = $self->stream_id;

    # Preserve any existing on_data callback for other streams
    my $original_on_data = $session->{con}{on_data};

    $session->{con}{on_data} = sub {
        my ($sid, $chunk) = @_;

        if ($sid != $stream_id) {
            return $original_on_data ? $original_on_data->($sid, $chunk) : 1;
        }

        $self->enqueue_bytes($chunk);
        return 1;
    };

    $self->_data_callback_added(1);
}

# Read next gRPC-framed message from client stream
sub recv_message {
    my ($self) = @_;

    croak 'Stream already closed' if $self->_closed;
    croak 'Deadline exceeded' if time() > $self->_deadline;

    $self->_setup_data_callback;

    if ($self->_recv_queue_size >= $self->max_queue_size * 1024) {
        croak 'Queue full (max_queue_size=' . $self->max_queue_size . ' KB): receiver is too slow';
    }

    while (scalar @{ $self->_recv_queue } > 0) {
        my $chunk = shift @{ $self->_recv_queue };
        $self->_recv_queue_size($self->_recv_queue_size - length($chunk));
        $self->enqueue_bytes($chunk);
    }

    if (scalar @{ $self->_frame_queue } > 0) {
        return shift @{ $self->_frame_queue };
    }

    return undef;
}

sub _ensure_headers_sent {
    my ($self) = @_;
    return if $self->_headers_sent;

    my $con = $self->session->{con};
    croak 'No HTTP/2 connection available on session' unless $con;
    $con->send_headers(
        $self->stream_id,
        [
            ':status'      => '200',
            'content-type' => 'application/grpc',
            'trailer'      => 'grpc-status, grpc-message',
        ],
        0,
    );
    $self->_headers_sent(1);
}

# Send gRPC-framed message to client
sub send_message {
    my ($self, $msg) = @_;

    croak 'Stream already closed' if $self->_closed;
    croak 'Deadline exceeded' if time() > $self->_deadline;

    $self->_ensure_headers_sent;

    my $framed = Google::gRPC::Framing::pack_frame($msg);

    my $con = $self->session->{con};
    $con->send_data($self->stream_id, $framed, 0);

    return 1;
}

# Send trailers and half-close send side
sub finish {
    my ($self) = @_;
    
    croak "Stream already closed" if $self->_closed;
    
    # Send trailers with OK status
    $self->_send_trailers(0, 'OK');
    
    $self->_closed(1);
    
    return 1;
}

# Send error trailers and close stream
sub abort {
    my ($self, $status_code, $message) = @_;
    
    croak "Stream already closed" if $self->_closed;
    
    # Send error trailers
    $self->_send_trailers($status_code, $message // '');
    
    $self->_closed(1);
    
    return 1;
}

# Send trailers
sub _send_trailers {
    my ($self, $status_code, $message) = @_;

    my @status = ('grpc-status' => "$status_code");
    if (defined $message && length $message) {
        push @status, 'grpc-message' => Google::gRPC::Server::_percent_encode($message);
    }

    my $session = $self->session;
    my $con     = $session->{con};

    if (!$self->_headers_sent) {
        unshift @status, ':status' => '200', 'content-type' => 'application/grpc';
        $con->send_headers($self->stream_id, \@status, 1);
        $self->_headers_sent(1);
        return 1;
    }

    if (Scalar::Util::blessed($session) && $session->can('_flush_trailers')) {
        $session->{_grpc_trailers}{ $self->stream_id } = \@status;
        $session->_flush_trailers;
    } else {
        $con->send_headers($self->stream_id, \@status, 1);
    }

    return 1;
}

1;

__END__

=encoding utf8

=head1 NAME

Google::gRPC::Server::StreamContext - Server-side streaming context for gRPC handlers

=head1 SYNOPSIS

    # Client-streaming handler
    $server->register_method(
        'helloworld.Greeter',
        'UploadMessages',
        {
            handler        => sub {
                my ($ctx) = @_;
                my $count = 0;
                while (my $msg = $ctx->recv_message()) {
                    $count++;
                    # Process each message
                }
                return { count => $count };
            },
            streaming_type => 'client_stream',
            request_class  => 'UploadRequest',
            response_class => 'UploadResponse',
        },
    );

    # Bidi-streaming handler
    $server->register_method(
        'helloworld.Greeter',
        'BidiChat',
        {
            handler        => sub {
                my ($ctx) = @_;
                while (my $msg = $ctx->recv_message()) {
                    $ctx->send_message('Echo: ' . $msg);
                }
            },
            streaming_type => 'bidi',
            request_class  => 'ChatMessage',
            response_class => 'ChatMessage',
        },
    );

=head1 DESCRIPTION

C<Google::gRPC::Server::StreamContext> provides the streaming API for server-side
RPC handlers. It is passed to streaming handlers and provides methods to receive
messages from clients and send responses.

=head1 METHODS

=over 4

=item $ctx->recv_message()

Read the next gRPC-framed message from the client stream.

Returns the message object, or C<undef> on end-of-stream.

May C<croak> if:
- Stream is already closed
- Deadline has been exceeded
- Queue is full (backpressure)

=item $ctx->send_message($message)

Send a gRPC-framed message to the client.

Returns C<1> on success, C<undef> on failure.

May C<croak> if:
- Stream is already closed
- Deadline has been exceeded

=item $ctx->finish()

Send trailers and half-close the send side of the stream.

Returns C<1> on success.

=item $ctx->abort($status_code, $message)

Send error trailers and close the stream.

Returns C<1>.

=back

=head1 PARAMETERS

=over 4

=item max_queue_size

Maximum queue size in KB before applying backpressure (default: C<100>).

When the receive queue exceeds this size, C<recv_message()> will C<croak> with an error message
indicating the receiver is too slow.

=back

=for Pod::Coverage recv_message send_message finish abort
