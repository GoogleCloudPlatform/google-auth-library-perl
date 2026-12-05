package Google::Cloud::Transport::Adapter::HTTPTiny;

use strict;
use warnings;
use Moo;
use HTTP::Tiny;
use Future;
use Carp qw(croak);
use Log::Any qw($log);

use Google::Cloud::Transport::Configuration;

our $VERSION = '0.061';

with 'Google::Cloud::Transport::Role::Adapter';

has configuration => (
    is      => 'ro',
    default => sub { Google::Cloud::Transport::Configuration->new() },
);

has user_agent => (
    is      => 'rw',
    lazy    => 1,
    builder => '_build_user_agent',
);

sub _build_user_agent {
    my ($self) = @_;
    my %opts = (
        timeout    => $self->configuration->timeout,
        agent      => 'google-cloud-perl-transport-httptiny/' . $VERSION,
        verify_SSL => $self->configuration->ssl_verify_host ? 1 : 0,
    );
    if (my $ca_file = $self->configuration->ssl_ca_file) {
        $opts{SSL_options} = { SSL_ca_file => $ca_file };
    }
    return HTTP::Tiny->new(%opts);
}

sub request {
    my ($self, %args) = @_;

    my $method  = uc($args{method} || 'GET');
    my $url     = $args{url} || $args{path};
    my $headers = $args{headers} || {};
    my $body    = $args{body};
    my $timeout = $args{timeout};

    unless ($url) {
        return Future->fail('URL/Path is required', 'Transport');
    }

    $log->debugf('HTTPTiny Request: %s %s', $method, $url) if $log;

    my $ua = $self->user_agent;
    if (defined $timeout) {
        $ua = HTTP::Tiny->new(
            timeout    => $timeout,
            agent      => 'google-cloud-perl-transport-httptiny/' . $VERSION,
            verify_SSL => $self->configuration->ssl_verify_host ? 1 : 0,
        );
    }

    my %req_opts = (headers => $headers);
    if (defined $body) {
        $req_opts{content} = ref($body) eq 'SCALAR' ? $$body : $body;
    }

    my $res = $ua->request($method, $url, \%req_opts);
    my $status_line = ($res->{status} // 599) . ' ' . ($res->{reason} // 'Internal Exception');
    $log->debugf('HTTPTiny Response: %s', $status_line) if $log;

    my $future = Future->new;
    if ($res->{success}) {
        $future->done($res->{content} // '', $res->{headers} || {});
    } else {
        $future->fail($status_line, 'Transport', $res);
    }
    return $future;
}

sub start_stream {
    my ($self, %args) = @_;

    my $method   = uc($args{method} || 'GET');
    my $url      = $args{url} || $args{path};
    my $headers  = $args{headers} || {};
    my $body     = $args{body};
    my $on_data  = $args{on_data} or croak 'on_data callback is required';
    my $on_eof   = $args{on_eof};
    my $on_error = $args{on_error};

    unless ($url) {
        croak 'URL/Path is required';
    }

    my %req_opts = (
        headers       => $headers,
        data_callback => sub {
            my ($chunk, $res) = @_;
            $on_data->($chunk);
        },
    );
    if (defined $body) {
        $req_opts{content} = ref($body) eq 'SCALAR' ? $$body : $body;
    }

    my $res = $self->user_agent->request($method, $url, \%req_opts);
    my $status_line = ($res->{status} // 599) . ' ' . ($res->{reason} // 'Internal Exception');

    if ($res->{success}) {
        $on_eof->() if $on_eof;
    } else {
        $on_error->($status_line, $res) if $on_error;
    }

    return Google::Cloud::Transport::Adapter::HTTPTiny::StreamHandle->new(response => $res);
}

package Google::Cloud::Transport::Adapter::HTTPTiny::StreamHandle;
use Moo;
use Carp qw(croak);

has response => (is => 'ro', required => 1);
sub write        { croak 'HTTP::Tiny does not support bidirectional streaming write'; }
sub close_write  { return 1; }
sub get_metadata { my ($self) = @_; return $self->response->{headers} || {}; }
sub pause        { return 1; }
sub resume       { return 1; }
sub cancel       { return 1; }

with 'Google::Cloud::Transport::Role::Stream';

1;

__END__

=head1 NAME

Google::Cloud::Transport::Adapter::HTTPTiny - Perl core HTTP::Tiny backend for Pluggable Transport

=head1 DESCRIPTION

C<Google::Cloud::Transport::Adapter::HTTPTiny> implements
L<Google::Cloud::Transport::Role::Adapter> using Perl core L<HTTP::Tiny>,
avoiding the non-core L<LWP::UserAgent> dependency tree.

=cut
