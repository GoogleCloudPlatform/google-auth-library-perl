package DBI::EventLoop::EV;

use strict;
use warnings;
use parent 'DBI::EventLoop';

use EV ();

our $VERSION = '0.01';

sub new {
    my ($class, %opts) = @_;
    my $self = $class->SUPER::new(%opts);
    $self->{_watchers} = {};
    return $self;
}

sub watch_fd {
    my ($self, $fd, $mode, $on_ready_cb) = @_;
    $mode = 'r' unless defined $mode;
    delete $self->{_watchers}{$fd};

    my $events = 0;
    $events |= EV::READ()  if index($mode, 'r') >= 0;
    $events |= EV::WRITE() if index($mode, 'w') >= 0;

    $self->{_watchers}{$fd} = EV::io(
        $fd,
        $events,
        sub {
            my ($w, $revents) = @_;
            if ($revents & EV::READ()) {
                $self->_dispatch_ready($on_ready_cb, 'r');
            }
            if ($revents & EV::WRITE()) {
                $self->_dispatch_ready($on_ready_cb, 'w');
            }
            return;
        },
    );
    return;
}

sub unwatch_fd {
    my ($self, $fd) = @_;
    delete $self->{_watchers}{$fd};
    return;
}

sub watch_poll {
    my ($self, $interval_ms, $on_ready_cb) = @_;
    my $after = (defined($interval_ms) && $interval_ms > 0) ? ($interval_ms / 1000) : 0.01;
    $self->{_poll_timer} = EV::timer(
        $after,
        $after,
        sub {
            $self->_dispatch_ready($on_ready_cb, 'r');
            return;
        },
    );
    return;
}

sub unwatch_poll {
    my ($self) = @_;
    delete $self->{_poll_timer};
    return;
}

sub wait_ready {
    my ($self, $h, $mode) = @_;
    EV::run(EV::RUN_ONCE());
    return;
}

1;

__END__

=head1 NAME

DBI::EventLoop::EV - EV event-loop backend for DBI::EventLoop

=head1 VERSION

Version 0.01

=head1 SYNOPSIS

    use DBI qw(:async);
    use DBI::EventLoop::EV;
    use EV;

    my $el  = DBI::EventLoop::EV->new;
    my $dbh = DBI->connect($dsn, $user, $pass, {
        RaiseError => 1,
        Async      => $el,
    });

    my $sth = $dbh->prepare('SELECT id, name FROM users');
    $sth->execute();
    if ($dbh->{AsyncWantRead} || $dbh->{AsyncWantWrite}) {
        $el->on_ready(sub { my ($h, $rv, $err) = @_; die $err if defined $err; EV::break(); });
        EV::run();
    }

=head1 DESCRIPTION

C<DBI::EventLoop::EV> integrates L<DBI::EventLoop> with L<EV>. Loading the
module has no global side effects; attach an instance explicitly per handle
via C<< Async => DBI::EventLoop::EV->new >>. By default it registers only FD
and poll readiness watchers, leaving callers in explicit non-blocking mode.
Passing C<< yield => 1 >> to C<new()> enables C<on_wait> using
C<EV::run(EV::RUN_ONCE())> (discouraged inside re-entrant EV callbacks).

=head1 METHODS

Inherits C<import>, C<register>, C<attach>, and C<build_watcher> from
L<DBI::EventLoop> and implements C<new>, C<watch_fd>, C<unwatch_fd>,
C<watch_poll>, C<unwatch_poll>, and C<wait_ready>.

=head1 AUTHOR

C.J. Collier <cjac@google.com>

=head1 LICENSE AND COPYRIGHT

Copyright 2026 Google LLC. Licensed under the Apache License, Version 2.0.

=cut
