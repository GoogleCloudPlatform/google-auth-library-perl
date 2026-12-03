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
use DBI::EventLoop::AnyEvent yield => 1;

my $NL = "\n";

is(DBI::EventLoop->default(), 'DBI::EventLoop::AnyEvent', 'use DBI::EventLoop::AnyEvent auto-registered backend');

my $dbh = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => 1,
});
ok($dbh, 'connected with Async => 1');

my $pipe_w      = (tied(%$dbh) || $dbh)->{mock_pipe_write};
my $timer_fired = 0;
my $t_other     = AnyEvent->timer(after => 0.01, cb => sub { $timer_fired = 1; return; });
my $t_data      = AnyEvent->timer(after => 0.03, cb => sub { $pipe_w->syswrite('401,AERow' . $NL); return; });

my $rows = $dbh->selectall_arrayref('SELECT id, name FROM ae_test');
is_deeply($rows, [ ['401', 'AERow'] ], 'AnyEvent yield => 1 selectall_arrayref returned rows');
cmp_ok($timer_fired, '==', 1, 'concurrent AnyEvent timer fired while DB query yielded');

# Explicit non-blocking mode
DBI::EventLoop::AnyEvent->register();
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
my $done_cv = AnyEvent->condvar;
my $t2 = AnyEvent->timer(
    after => 0.02,
    cb    => sub { $pipe_w2->syswrite('402,ExplicitAE' . $NL); return; },
);
my $t_check = AnyEvent->timer(
    after    => 0.01,
    interval => 0.01,
    cb       => sub { $done_cv->send() unless $dbh2->{AsyncWantRead}; return; },
);
$done_cv->recv;
is_deeply($sth2->fetch_async_row(), ['402', 'ExplicitAE'], 'AnyEvent watcher drove readiness callback');

undef $t_other;
undef $t_data;
undef $t2;
undef $t_check;
DBI::EventLoop->unregister();
$dbh->{Async}  = 0;
$dbh2->{Async} = 0;
$dbh->disconnect();
$dbh2->disconnect();

done_testing();
