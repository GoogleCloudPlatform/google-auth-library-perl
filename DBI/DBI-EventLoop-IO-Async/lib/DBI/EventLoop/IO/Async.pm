package DBI::EventLoop::IO::Async;

use strict;
use warnings;
use parent 'DBI::EventLoop';

use Carp qw(croak);
use IO::Async::Handle ();
use IO::Async::Loop ();
use IO::Async::Timer::Periodic ();

our $VERSION = '0.01';

sub new {
    my ($class, %opts) = @_;
    my $self = $class->SUPER::new(%opts);
    $self->{loop}     ||= IO::Async::Loop->new();
    $self->{_handles} = {};
    return $self;
}

sub watch_fd {
    my ($self, $fd, $mode, $on_ready_cb) = @_;
    $mode = 'r' unless defined $mode;
    $self->unwatch_fd($fd) if $self->{_handles}{$fd};

    open my $fh, '<&', $fd
        or croak('Cannot dup fd ' . $fd . ': ' . $!);

    my %args = (read_handle => $fh);
    if (index($mode, 'r') >= 0) {
        $args{on_read_ready} = sub {
            $self->_dispatch_ready($on_ready_cb, 'r');
            return;
        };
    }
    if (index($mode, 'w') >= 0) {
        $args{write_handle}   = $fh;
        $args{on_write_ready} = sub {
            $self->_dispatch_ready($on_ready_cb, 'w');
            return;
        };
    }

    my $handle = IO::Async::Handle->new(%args);
    $self->{_handles}{$fd} = $handle;
    $self->{loop}->add($handle);
    return;
}

sub unwatch_fd {
    my ($self, $fd) = @_;
    my $handle = delete $self->{_handles}{$fd};
    if ($handle) {
        $self->{loop}->remove($handle);
    }
    return;
}

sub watch_poll {
    my ($self, $interval_ms, $on_ready_cb) = @_;
    $self->unwatch_poll();
    my $interval = (defined($interval_ms) && $interval_ms > 0) ? ($interval_ms / 1000) : 0.01;
    my $timer = IO::Async::Timer::Periodic->new(
        interval => $interval,
        on_tick  => sub {
            $self->_dispatch_ready($on_ready_cb, 'r');
            return;
        },
    );
    $timer->start();
    $self->{loop}->add($timer);
    $self->{_poll_timer} = $timer;
    return;
}

sub unwatch_poll {
    my ($self) = @_;
    if (my $timer = delete $self->{_poll_timer}) {
        $timer->stop();
        $self->{loop}->remove($timer);
    }
    return;
}

sub wait_ready {
    my ($self, $h, $mode) = @_;
    $self->{loop}->loop_once();
    return;
}

1;

__END__

=head1 NAME

DBI::EventLoop::IO::Async - IO::Async backend for DBI::EventLoop

=head1 VERSION

Version 0.01

=head1 SYNOPSIS

    use DBI qw(:async);
    use IO::Async::Loop;
    use DBI::EventLoop::IO::Async;

    my $loop = IO::Async::Loop->new();
    my $el   = DBI::EventLoop::IO::Async->new(loop => $loop);

    my $dbh = DBI->connect($dsn, $user, $pass, {
        RaiseError => 1,
        Async      => $el,
    });

    my $sth = $dbh->prepare('SELECT id, name FROM users');
    $sth->execute();
    if ($dbh->{AsyncWantRead}) {
        $el->on_ready(sub {
            my ($rv, $err) = @_;
            die $err if defined $err;
            while (my $row = $sth->fetch_async_row()) {
                last if DBI::is_wouldblock($row);
                ...
            }
            $loop->stop();
        });
    }
    $loop->run();

=head1 DESCRIPTION

C<DBI::EventLoop::IO::Async> integrates L<DBI::EventLoop> with
L<IO::Async::Loop>. File descriptors are duplicated via C<dup(2)> (C<'E<lt>&'>)
so removing an L<IO::Async::Handle> never closes the driver's socket.

=head1 METHODS

Inherits C<import>, C<register>, C<attach>, and C<build_watcher> from
L<DBI::EventLoop> and implements C<new>, C<watch_fd>, C<unwatch_fd>,
C<watch_poll>, C<unwatch_poll>, and C<wait_ready>.

=head1 AUTHOR

C.J. Collier <cjac@google.com>

=head1 LICENSE AND COPYRIGHT

Copyright 2026 Google LLC. Licensed under the Apache License, Version 2.0.

=cut
