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
use DBI::EventLoop::Mojo;
use Mojo::IOLoop ();

my $NL = "\n";

is(DBI::EventLoop->default(), undef, 'bare use DBI::EventLoop::Mojo has no global side effects');

# 1. Explicit non-blocking mode with per-handle Async => $el and on_ready()
my $el2  = DBI::EventLoop::Mojo->new();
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
    Mojo::IOLoop->stop();
    return;
});
my $pipe_w2 = (tied(%$dbh2) || $dbh2)->{mock_pipe_write};
Mojo::IOLoop->timer(0.02 => sub { $pipe_w2->syswrite('502,ExplicitMojo' . $NL); return; });
Mojo::IOLoop->start();
cmp_ok($ready_rv, '==', 1, 'Mojo on_ready callback received completion return value');
is($ready_err, undef, 'Mojo on_ready callback received undef error');
is_deeply($sth2->fetch_async_row(), ['502', 'ExplicitMojo'], 'Mojo watcher drove readiness callback');

# 2. Optional yield => 1 cooperative mode via explicit per-handle instance
my $el  = DBI::EventLoop::Mojo->new(yield => 1);
my $dbh = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => $el,
});
ok($dbh, 'connected with explicit Async => Mojo->new(yield => 1)');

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

$dbh->{Async}  = 0;
$dbh2->{Async} = 0;
$dbh->disconnect();
$dbh2->disconnect();

done_testing();
