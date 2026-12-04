package DBI::EventLoop::Mojo;

use strict;
use warnings;
use parent 'DBI::EventLoop';

use Carp qw(croak);
use Mojo::IOLoop ();

our $VERSION = '0.01';

sub new {
    my ($class, %opts) = @_;
    my $self = $class->SUPER::new(%opts);
    $self->{reactor}  ||= Mojo::IOLoop->singleton->reactor;
    $self->{_handles} = {};
    return $self;
}

sub watch_fd {
    my ($self, $fd, $mode, $on_ready_cb) = @_;
    $mode = 'r' unless defined $mode;
    $self->unwatch_fd($fd) if $self->{_handles}{$fd};

    open my $fh, '<&', $fd
        or croak('Cannot dup fd ' . $fd . ': ' . $!);
    $self->{_handles}{$fd} = $fh;

    my $reactor = $self->{reactor};
    $reactor->io(
        $fh => sub {
            my ($r, $writable) = @_;
            my $revents = $writable ? 'w' : 'r';
            $self->_dispatch_ready($on_ready_cb, $revents);
            return;
        },
    )->watch(
        $fh,
        index($mode, 'r') >= 0 ? 1 : 0,
        index($mode, 'w') >= 0 ? 1 : 0,
    );
    return;
}

sub unwatch_fd {
    my ($self, $fd) = @_;
    my $fh = delete $self->{_handles}{$fd};
    if ($fh) {
        $self->{reactor}->remove($fh);
    }
    return;
}

sub watch_poll {
    my ($self, $interval_ms, $on_ready_cb) = @_;
    $self->unwatch_poll();
    my $after = (defined($interval_ms) && $interval_ms > 0) ? ($interval_ms / 1000) : 0.01;
    $self->{_poll_id} = $self->{reactor}->recurring(
        $after => sub {
            $self->_dispatch_ready($on_ready_cb, 'r');
            return;
        },
    );
    return;
}

sub unwatch_poll {
    my ($self) = @_;
    if (defined(my $id = delete $self->{_poll_id})) {
        $self->{reactor}->remove($id);
    }
    return;
}

sub wait_ready {
    my ($self, $h, $mode) = @_;
    $self->{reactor}->one_tick();
    return;
}

1;

__END__

=head1 NAME

DBI::EventLoop::Mojo - Mojo::IOLoop backend for DBI::EventLoop

=head1 VERSION

Version 0.01

=head1 SYNOPSIS

    use DBI qw(:async);
    use DBI::EventLoop::Mojo;
    use Mojo::IOLoop;

    my $el  = DBI::EventLoop::Mojo->new;
    my $dbh = DBI->connect($dsn, $user, $pass, {
        RaiseError => 1,
        Async      => $el,
    });

    my $sth  = $dbh->prepare('SELECT id, name FROM users');
    $sth->execute();

    my $done = 0;
    my $drain;
    $drain = sub {
        my ($h, $rv, $err) = @_;
        if (defined $err) {
            $done = 1;
            undef $drain;
            Mojo::IOLoop->stop if Mojo::IOLoop->is_running;
            die $err;
        }
        while (my $row = $sth->fetch_async_row) {
            ...
        }
        if (DBI::is_wouldblock($sth)) {
            $el->on_ready($drain);
            return;
        }
        $done = 1;
        undef $drain;
        Mojo::IOLoop->stop if Mojo::IOLoop->is_running;
    };

    if ($dbh->{AsyncWantRead} || $dbh->{AsyncWantWrite}) {
        $el->on_ready($drain);
    }
    else {
        $drain->($dbh, 1, undef);
    }
    Mojo::IOLoop->start unless $done;

=head1 DESCRIPTION

C<DBI::EventLoop::Mojo> integrates L<DBI::EventLoop> with L<Mojo::IOLoop>'s
reactor. Loading the module has no global side effects; attach an instance
explicitly per handle via C<< Async => DBI::EventLoop::Mojo->new >>. File
descriptors are duplicated via C<dup(2)> (C<'E<lt>&'>) so removing a watcher
never closes the driver's underlying socket.

=head1 METHODS

Inherits C<import>, C<register>, C<attach>, and C<build_watcher> from
L<DBI::EventLoop> and implements C<new>, C<watch_fd>, C<unwatch_fd>,
C<watch_poll>, C<unwatch_poll>, and C<wait_ready>.

=head1 AUTHOR

C.J. Collier <cjac@google.com>

=head1 LICENSE AND COPYRIGHT

Copyright 2026 Google LLC. Licensed under the Apache License, Version 2.0.

=cut
