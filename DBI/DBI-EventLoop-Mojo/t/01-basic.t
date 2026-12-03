use strict;
use warnings;
use Test::More;

BEGIN {
    my $has_eventloop = eval { require DBI::EventLoop; 1; };
    if (!$has_eventloop) {
        plan skip_all => 'DBI::EventLoop (DBI non-blocking core) not installed';
    }
}

use DBI qw(:async);
use DBI::EventLoop::Mojo yield => 1;
use Mojo::IOLoop ();

my $NL = "\n";

is(DBI::EventLoop->default(), 'DBI::EventLoop::Mojo', 'use DBI::EventLoop::Mojo auto-registered backend');

my $dbh = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => 1,
});
ok($dbh, 'connected with Async => 1');

my $pipe_w      = (tied(%$dbh) || $dbh)->{mock_pipe_write};
my $timer_fired = 0;
Mojo::IOLoop->timer(0.01 => sub { $timer_fired = 1; return; });
Mojo::IOLoop->timer(0.03 => sub { $pipe_w->syswrite('501,MojoRow' . $NL); return; });

my $sth = $dbh->prepare('SELECT id, name FROM mojo_test');
$sth->execute();
my @rows;
while (my @r = $sth->fetchrow_array) {
    push @rows, \@r;
}
is_deeply(\@rows, [ ['501', 'MojoRow'] ], 'Mojo yield => 1 fetchrow_array returned rows');
cmp_ok($timer_fired, '==', 1, 'concurrent Mojo::IOLoop timer fired while DB query yielded');

# Explicit non-blocking mode
DBI::EventLoop::Mojo->register();
my $dbh2 = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => 1,
});
ok(!$dbh2->{AsyncWatcher}{on_wait}, 'explicit mode omits on_wait');
my $sth2 = $dbh2->prepare('SELECT 2');
$sth2->execute();
ok(DBI::is_wouldblock($sth2->err), 'explicit mode sets WOULDBLOCK');

my $pipe_w2 = (tied(%$dbh2) || $dbh2)->{mock_pipe_write};
Mojo::IOLoop->timer(0.02 => sub { $pipe_w2->syswrite('502,ExplicitMojo' . $NL); return; });
Mojo::IOLoop->singleton->reactor->one_tick() while $dbh2->{AsyncWantRead};
is_deeply($sth2->fetch_async_row(), ['502', 'ExplicitMojo'], 'Mojo watcher drove readiness callback');

DBI::EventLoop->unregister();
$dbh->{Async}  = 0;
$dbh2->{Async} = 0;
$dbh->disconnect();
$dbh2->disconnect();

done_testing();
