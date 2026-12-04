use strict;
use warnings;
use Test::More;

BEGIN {
    my $has_eventloop = eval { require DBI::EventLoop; 1; };
    if (!$has_eventloop) {
        plan skip_all => 'DBI::EventLoop (DBI non-blocking core) not installed';
    }
}

use AnyEvent ();
use DBI qw(:async);
use DBI::EventLoop::AnyEvent;

my $NL = "\n";

is(DBI::EventLoop->default(), undef, 'bare use DBI::EventLoop::AnyEvent has no global side effects');

# 1. Explicit non-blocking mode with per-handle Async => $el and on_ready()
my $el2  = DBI::EventLoop::AnyEvent->new();
my $dbh2 = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => $el2,
});
ok($dbh2, 'connected with explicit per-handle Async => $el2');
ok(!$dbh2->{AsyncWatcher}{on_wait}, 'explicit mode omits on_wait');

my $sth2 = $dbh2->prepare('SELECT 2');
$sth2->execute();
ok($dbh2->{AsyncWantRead}, 'AsyncWantRead set while in flight');
ok(DBI::is_wouldblock($sth2), 'explicit mode reports is_wouldblock($sth2)');
is($sth2->err, undef, 'would-block does not overload sth->err');

my $pipe_w2 = (tied(%$dbh2) || $dbh2)->{mock_pipe_write};
my $done_cv = AnyEvent->condvar;
$el2->on_ready(sub {
    my ($h, $rv, $err) = @_;
    $done_cv->send($rv, $err);
    return;
});
my $t2 = AnyEvent->timer(
    after => 0.02,
    cb    => sub { $pipe_w2->syswrite('402,ExplicitAE' . $NL); return; },
);
my ($ready_rv, $ready_err) = $done_cv->recv;
cmp_ok($ready_rv, '==', 1, 'AnyEvent on_ready callback received completion return value');
is($ready_err, undef, 'AnyEvent on_ready callback received undef error');
is_deeply($sth2->fetch_async_row(), ['402', 'ExplicitAE'], 'AnyEvent watcher drove readiness callback');

# 2. Optional yield => 1 cooperative mode via explicit per-handle instance
my $el  = DBI::EventLoop::AnyEvent->new(yield => 1);
my $dbh = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => $el,
});
ok($dbh, 'connected with explicit Async => AnyEvent->new(yield => 1)');

my $pipe_w      = (tied(%$dbh) || $dbh)->{mock_pipe_write};
my $timer_fired = 0;
my $t_other     = AnyEvent->timer(after => 0.01, cb => sub { $timer_fired = 1; return; });
my $t_data      = AnyEvent->timer(after => 0.03, cb => sub { $pipe_w->syswrite('401,AERow' . $NL); return; });

my $rows = $dbh->selectall_arrayref('SELECT id, name FROM ae_test');
is_deeply($rows, [ ['401', 'AERow'] ], 'AnyEvent yield => 1 selectall_arrayref returned rows');
cmp_ok($timer_fired, '==', 1, 'concurrent AnyEvent timer fired while DB query yielded');

undef $t_other;
undef $t_data;
undef $t2;
$dbh->{Async}  = 0;
$dbh2->{Async} = 0;
$dbh->disconnect();
$dbh2->disconnect();

done_testing();
