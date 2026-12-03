package DBI::EventLoop::AnyEvent;

use strict;
use warnings;
use parent 'DBI::EventLoop';

use AnyEvent ();

our $VERSION = '0.01';

sub new {
    my ($class, %opts) = @_;
    my $self = $class->SUPER::new(%opts);
    $self->{_watchers} = {};
    $self->{_cv}       = undef;
    return $self;
}

sub watch_fd {
    my ($self, $fd, $mode, $on_ready_cb) = @_;
    $mode = 'r' unless defined $mode;
    delete $self->{_watchers}{$fd};

    my @ws;
    if (index($mode, 'r') >= 0) {
        push @ws, AnyEvent->io(
            fh   => $fd,
            poll => 'r',
            cb   => sub { $self->_dispatch_ready($on_ready_cb, 'r'); return; },
        );
    }
    if (index($mode, 'w') >= 0) {
        push @ws, AnyEvent->io(
            fh   => $fd,
            poll => 'w',
            cb   => sub { $self->_dispatch_ready($on_ready_cb, 'w'); return; },
        );
    }
    $self->{_watchers}{$fd} = \@ws;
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
    $self->{_poll_timer} = AnyEvent->timer(
        after    => $after,
        interval => $after,
        cb       => sub { $self->_dispatch_ready($on_ready_cb, 'r'); return; },
    );
    return;
}

sub unwatch_poll {
    my ($self) = @_;
    delete $self->{_poll_timer};
    return;
}

sub on_ready_complete {
    my ($self, $rv) = @_;
    if (my $cv = delete $self->{_cv}) {
        $cv->send($rv);
    }
    return;
}

sub wait_ready {
    my ($self, $h, $mode) = @_;
    my $cv = AnyEvent->condvar;
    $self->{_cv} = $cv;
    return $cv->recv;
}

1;

__END__

=head1 NAME

DBI::EventLoop::AnyEvent - AnyEvent backend for DBI::EventLoop

=head1 VERSION

Version 0.01

=head1 SYNOPSIS

    use DBI qw(:async);
    use DBI::EventLoop::AnyEvent;
    use AnyEvent;

    my $el  = DBI::EventLoop::AnyEvent->new;
    my $dbh = DBI->connect($dsn, $user, $pass, {
        RaiseError => 1,
        Async      => $el,
    });

    my $sth = $dbh->prepare('SELECT id, name FROM users');
    $sth->execute();
    if ($dbh->{AsyncWantRead} || $dbh->{AsyncWantWrite}) {
        my $cv = AnyEvent->condvar;
        $el->on_ready(sub { my ($h, $rv, $err) = @_; $cv->send($rv, $err); });
        my ($rv, $err) = $cv->recv;
        die $err if defined $err;
    }

=head1 DESCRIPTION

C<DBI::EventLoop::AnyEvent> integrates L<DBI::EventLoop> with L<AnyEvent>.
Loading the module has no global side effects; attach an instance explicitly
per handle via C<< Async => DBI::EventLoop::AnyEvent->new >>. By default it
registers only FD and poll readiness watchers; passing C<< yield => 1 >> to
C<new()> enables C<on_wait> via C<AnyEvent-E<gt>condvar> (discouraged inside
re-entrant loop callbacks).

=head1 METHODS

Inherits C<import>, C<register>, C<attach>, and C<build_watcher> from
L<DBI::EventLoop> and implements C<new>, C<watch_fd>, C<unwatch_fd>,
C<watch_poll>, C<unwatch_poll>, C<on_ready_complete>, and C<wait_ready>.

=head1 AUTHOR

C.J. Collier <cjac@google.com>

=head1 LICENSE AND COPYRIGHT

Copyright 2026 Google LLC. Licensed under the Apache License, Version 2.0.

=cut
