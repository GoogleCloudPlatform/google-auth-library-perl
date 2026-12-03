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
use DBI::EventLoop::EV;
use EV ();

my $NL = "\n";

is(DBI::EventLoop->default(), undef, 'bare use DBI::EventLoop::EV has no global side effects');

# 1. Explicit non-blocking mode with per-handle Async => $el and on_ready()
my $el2  = DBI::EventLoop::EV->new();
my $dbh2 = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => $el2,
});
ok($dbh2, 'connected with explicit per-handle Async => $el2');
ok(!$dbh2->{AsyncWatcher}{on_wait}, 'explicit mode omits on_wait');

my $sth2 = $dbh2->prepare('SELECT 2');
my $rv2  = $sth2->execute();
is($rv2, '0E0', 'explicit mode returns 0E0 immediately');
ok($dbh2->{AsyncWantRead}, 'AsyncWantRead set while in flight');
ok(DBI::is_wouldblock($sth2), 'explicit mode reports is_wouldblock($sth2)');
is($sth2->err, undef, 'would-block does not overload sth->err');

my ($ready_h, $ready_rv, $ready_err);
$el2->on_ready(sub {
    ($ready_h, $ready_rv, $ready_err) = @_;
    EV::break();
    return;
});
my $pipe_w2 = (tied(%$dbh2) || $dbh2)->{mock_pipe_write};
my $t2      = EV::timer(0.02, 0, sub { $pipe_w2->syswrite('302,ExplicitEV' . $NL); return; });
EV::run();
cmp_ok($ready_rv, '==', 1, 'EV on_ready callback received completion return value');
is($ready_err, undef, 'EV on_ready callback received undef error');
is_deeply($sth2->fetch_async_row(), ['302', 'ExplicitEV'], 'EV watcher drove readiness callback without public ready methods');

# 2. Optional yield => 1 cooperative mode via explicit per-handle instance
my $el  = DBI::EventLoop::EV->new(yield => 1);
my $dbh = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => $el,
});
ok($dbh, 'connected with explicit Async => EV->new(yield => 1)');

my $pipe_w      = (tied(%$dbh) || $dbh)->{mock_pipe_write};
my $timer_fired = 0;
my $t_other     = EV::timer(0.01, 0, sub { $timer_fired = 1; return; });
my $t_data      = EV::timer(0.03, 0, sub { $pipe_w->syswrite('301,EVRow' . $NL); return; });

my $rows = $dbh->selectall_arrayref('SELECT id, name FROM ev_test');
is_deeply($rows, [ ['301', 'EVRow'] ], 'EV yield => 1 selectall_arrayref returned rows');
cmp_ok($timer_fired, '==', 1, 'concurrent EV timer fired while DB query yielded');

undef $t_other;
undef $t_data;
undef $t2;
$dbh->{Async}  = 0;
$dbh2->{Async} = 0;
$dbh->disconnect();
$dbh2->disconnect();

done_testing();
