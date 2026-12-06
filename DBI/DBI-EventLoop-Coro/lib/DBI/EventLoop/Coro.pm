package DBI::EventLoop::Coro;

use strict;
use warnings;
use parent 'DBI::EventLoop';

use AnyEvent ();
use Coro ();
use Coro::AnyEvent ();
use Coro::Signal ();

our $VERSION = '0.01';

sub new {
    my ($class, %opts) = @_;
    my $self = $class->SUPER::new(%opts);
    $self->{_watchers}  = {};
    $self->{_wait_sigs} = [];
    $self->{_busy_sig}  = Coro::Signal->new();
    $self->{_owner}     = undef;
    return $self;
}

sub is_yielding {
    my ($self) = @_;
    return exists $self->{yield} ? ($self->{yield} ? 1 : 0) : 1;
}

sub watch_fd {
    my ($self, $fd, $mode, $on_ready_cb) = @_;
    $mode = 'r' unless defined $mode;
    my $dbh = $self->{dbh};
    if ($dbh && !$dbh->{AsyncMultiplex}) {
        $self->{_owner} = $Coro::current;
    }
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
    if (@{ $self->{_wait_sigs} }) {
        my @sigs = splice @{ $self->{_wait_sigs} };
        for my $sig (@sigs) {
            $sig->broadcast();
        }
    }
    else {
        $self->{_owner} = undef;
        $self->{_busy_sig}->broadcast();
    }
    return;
}

sub wait_ready {
    my ($self, $h, $mode) = @_;
    my $dbh = $self->{dbh};
    return unless $dbh;

    my $wait_sig = Coro::Signal->new();
    push @{ $self->{_wait_sigs} }, $wait_sig;
    if (!$dbh->{AsyncMultiplex}) {
        $self->{_owner} = $Coro::current;
    }

    $wait_sig->wait();

    if ($self->{_owner} && $self->{_owner} == $Coro::current) {
        $self->{_owner} = undef;
        $self->{_busy_sig}->broadcast();
    }
    return;
}

sub wait_busy {
    my ($self, $h, $mode) = @_;
    return 0 if $self->{_owner} && $self->{_owner} == $Coro::current;
    $self->{_busy_sig}->wait();
    return 1;
}

1;

__END__

=head1 NAME

DBI::EventLoop::Coro - Cooperative stackful-coroutine DBI::EventLoop backend using Coro

=head1 VERSION

Version 0.01

=head1 SYNOPSIS

    use DBI qw(:async);
    use DBI::EventLoop::Coro;
    use Coro;

    my $dbh = DBI->connect($dsn, $user, $pass, {
        RaiseError => 1,
        Async      => DBI::EventLoop::Coro->new,
    });

    # Existing synchronous DBI code yields cooperatively between Coro fibers:
    my $sth = $dbh->prepare('SELECT id, name FROM users WHERE active = ?');
    $sth->execute(1);
    while (my @row = $sth->fetchrow_array) {
        ...
    }

=head1 DESCRIPTION

C<DBI::EventLoop::Coro> is a L<DBI::EventLoop> backend powered by L<Coro> and
L<Coro::AnyEvent>. Loading it via C<use DBI::EventLoop::Coro;> has no global
side effects; attach an instance explicitly per handle via
C<< Async => DBI::EventLoop::Coro->new >> (or opt in explicitly to a
process-wide default via C<< DBI::EventLoop->set_default('DBI::EventLoop::Coro') >>).

Both C<on_wait> (cooperative yielding on C<DBI_ASYNC_WOULDBLOCK>) and
C<on_busy> (cross-coroutine serialization on non-multiplexed handles) are
enabled by default, allowing unmodified synchronous DBI idioms such as
C<fetchrow_array>, C<selectall_arrayref>, C<do>, and C<execute_for_fetch> to
yield transparently across coroutines while still rejecting same-coroutine
re-entrancy.

=head1 METHODS

Inherits C<import>, C<register>, C<attach>, and C<build_watcher> from
L<DBI::EventLoop> and implements C<new>, C<is_yielding>, C<watch_fd>,
C<unwatch_fd>, C<watch_poll>, C<unwatch_poll>, C<on_ready_complete>,
C<wait_ready>, and C<wait_busy>.

=head1 AUTHOR

C.J. Collier <cjac@google.com>

=head1 LICENSE AND COPYRIGHT

Copyright 2026 Google LLC. Licensed under the Apache License, Version 2.0.

=cut
