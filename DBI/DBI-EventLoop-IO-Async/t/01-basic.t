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
use IO::Async::Loop ();
use IO::Async::Timer::Countdown ();
use DBI::EventLoop::IO::Async;

my $NL = "\n";

is(DBI::EventLoop->default(), undef, 'bare use DBI::EventLoop::IO::Async has no global side effects');

my $loop = IO::Async::Loop->new();

# 1. Explicit non-blocking mode with non-singleton IO::Async::Loop and on_ready()
my $el2  = DBI::EventLoop::IO::Async->new(loop => $loop);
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

my ($ready_h, $ready_rv, $ready_err);
$el2->on_ready(sub {
    ($ready_h, $ready_rv, $ready_err) = @_;
    $loop->stop();
    return;
});
my $pipe_w2 = (tied(%$dbh2) || $dbh2)->{mock_pipe_write};
my $t3      = IO::Async::Timer::Countdown->new(
    delay     => 0.02,
    on_expire => sub { $pipe_w2->syswrite('602,ExplicitIOA' . $NL); return; },
);
$t3->start();
$loop->add($t3);
$loop->run();
cmp_ok($ready_rv, '==', 1, 'IO::Async on_ready callback received completion return value');
is($ready_err, undef, 'IO::Async on_ready callback received undef error');
is_deeply($sth2->fetch_async_row(), ['602', 'ExplicitIOA'], 'IO::Async watcher drove readiness callback');

# 2. Optional yield => 1 cooperative mode via explicit per-handle instance
my $el  = DBI::EventLoop::IO::Async->new(loop => $loop, yield => 1);
my $dbh = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => $el,
});
ok($dbh, 'connected with explicit Async => IO::Async->new(loop => $loop, yield => 1)');

my $pipe_w      = (tied(%$dbh) || $dbh)->{mock_pipe_write};
my $timer_fired = 0;
my $t1 = IO::Async::Timer::Countdown->new(
    delay     => 0.01,
    on_expire => sub { $timer_fired = 1; return; },
);
my $t2 = IO::Async::Timer::Countdown->new(
    delay     => 0.03,
    on_expire => sub { $pipe_w->syswrite('601,IOAsyncRow' . $NL); return; },
);
$t1->start();
$t2->start();
$loop->add($t1);
$loop->add($t2);

my $rows = $dbh->selectall_arrayref('SELECT id, name FROM ioa_test');
is_deeply($rows, [ ['601', 'IOAsyncRow'] ], 'IO::Async yield => 1 selectall_arrayref returned rows');
cmp_ok($timer_fired, '==', 1, 'concurrent IO::Async timer fired while DB query yielded');

$dbh->{Async}  = 0;
$dbh2->{Async} = 0;
$dbh->disconnect();
$dbh2->disconnect();

done_testing();
