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
use DBI::EventLoop::EV yield => 1;
use EV ();

my $NL = "\n";

is(DBI::EventLoop->default(), 'DBI::EventLoop::EV', 'use DBI::EventLoop::EV auto-registered backend');

my $dbh = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => 1,
});
ok($dbh, 'connected with Async => 1');

my $pipe_w      = (tied(%$dbh) || $dbh)->{mock_pipe_write};
my $timer_fired = 0;
my $t_other     = EV::timer(0.01, 0, sub { $timer_fired = 1; return; });
my $t_data      = EV::timer(0.03, 0, sub { $pipe_w->syswrite('301,EVRow' . $NL); return; });

my $rows = $dbh->selectall_arrayref('SELECT id, name FROM ev_test');
is_deeply($rows, [ ['301', 'EVRow'] ], 'EV yield => 1 selectall_arrayref returned rows');
cmp_ok($timer_fired, '==', 1, 'concurrent EV timer fired while DB query yielded');

# Verify default non-yielding explicit mode omits on_wait
DBI::EventLoop::EV->register();
my $dbh2 = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => 1,
});
ok(!$dbh2->{AsyncWatcher}{on_wait}, 'explicit mode omits on_wait');
my $sth2 = $dbh2->prepare('SELECT 2');
my $rv2  = $sth2->execute();
is($rv2, '0E0', 'explicit mode returns 0E0 immediately');
ok(DBI::is_wouldblock($sth2->err), 'explicit mode sets WOULDBLOCK');

my $pipe_w2 = (tied(%$dbh2) || $dbh2)->{mock_pipe_write};
my $t2 = EV::timer(0.02, 0, sub { $pipe_w2->syswrite('302,ExplicitEV' . $NL); return; });
EV::run(EV::RUN_ONCE()) while $dbh2->{AsyncWantRead};
is_deeply($sth2->fetch_async_row(), ['302', 'ExplicitEV'], 'EV watcher drove readiness callback without public ready methods');

undef $t_other;
undef $t_data;
undef $t2;
DBI::EventLoop->unregister();
$dbh->{Async}  = 0;
$dbh2->{Async} = 0;
$dbh->disconnect();
$dbh2->disconnect();

done_testing();
