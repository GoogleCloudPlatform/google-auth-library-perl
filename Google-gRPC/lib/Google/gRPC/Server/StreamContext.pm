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

# Set up the data callback for streaming
sub _setup_data_callback {
    my ($self) = @_;
    return if $self->_data_callback_added;
    
    my $session = $self->session;
    my $stream_id = $self->stream_id;
    
    # Get the original on_data callback if any
    my $original_on_data = $session->{con}{on_data};
    
    # Set up our data callback that unpacks gRPC frames
    $session->{con}{on_data} = sub {
        my ($sid, $chunk) = @_;
        
        # Only process our stream
        return 1 if $sid != $stream_id;
        
        # Store chunk in queue for recv_message to read
        push @{$self->_recv_queue}, $chunk;
        $self->_recv_queue_size($self->_recv_queue_size + length($chunk));
        
        # Check backpressure
        if ($self->_recv_queue_size >= $self->max_queue_size * 1024) {
            croak "Queue full (max_queue_size=$self->max_queue_size KB): receiver is too slow";
        }
        
        # Return 1 to continue processing
        1;
    };
    
    $self->_data_callback_added(1);
}

# Read next gRPC-framed message from client stream
sub recv_message {
    my ($self) = @_;
    
    croak "Stream already closed" if $self->_closed;
    croak "Deadline exceeded" if time() > $self->_deadline;
    
    # Set up data callback if not already done
    $self->_setup_data_callback;
    
    # Check queue size for backpressure
    if ($self->_recv_queue_size >= $self->max_queue_size * 1024) {
        croak "Queue full (max_queue_size=$self->max_queue_size KB): receiver is too slow";
    }
    
    # Process any pending data chunks
    while (scalar @{$self->_recv_queue} > 0) {
        my $chunk = shift @{$self->_recv_queue};
        $self->_recv_queue_size($self->_recv_queue_size - length($chunk));
        
        # Unpack gRPC frames from the chunk
        my @frames;
        my $buf = $chunk;
        eval {
            @frames = Google::gRPC::Framing::unpack_frame(\$buf);
        };
        if ($@) {
            croak "Failed to unpack gRPC frame: $@";
        }
        
        # Return the first complete message
        if (@frames) {
            my $frame = $frames[0];
            if ($frame->{compressed}) {
                croak "Compressed messages not supported";
            }
            return $frame->{payload};
        }
        
        # If we have leftover data, put it back
        if (length($buf) > 0) {
            unshift @{$self->_recv_queue}, $buf;
            $self->_recv_queue_size($self->_recv_queue_size + length($buf));
        }
    }
    
    # No complete message available yet
    return undef;
}

# Send gRPC-framed message to client
sub send_message {
    my ($self, $msg) = @_;
    
    croak "Stream already closed" if $self->_closed;
    croak "Deadline exceeded" if time() > $self->_deadline;
    
    # Pack message with gRPC framing
    my $framed = Google::gRPC::Framing::pack_frame($msg);
    
    # Send DATA frame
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
    
    my @status = ('grpc-status' => $status_code);
    if (defined $message && length $message) {
        push @status, 'grpc-message' => Google::gRPC::Server::_percent_encode($message);
    }
    
    my $con = $self->session->{con};
    $con->send_headers($self->stream_id, \@status, 1);
    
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
