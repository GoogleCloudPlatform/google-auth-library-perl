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
use Coro ();
use Coro::AnyEvent ();
use DBI qw(:async);
use DBI::EventLoop::Coro;

my $NL = "\n";

sub _pipe_write {
    my ($dbh) = @_;
    my $inner = tied(%$dbh) || $dbh;
    return $inner->{mock_pipe_write};
}

is(DBI::EventLoop->default(), undef, 'bare use DBI::EventLoop::Coro has no global side effects');

my $el  = DBI::EventLoop::Coro->new();
my $dbh = DBI->connect('dbi:MockAsync:', '', '', {
    RaiseError => 1,
    PrintError => 0,
    Async      => $el,
});
ok($dbh, 'connected with explicit Async => $el');
ok(ref($dbh->{AsyncWatcher}) eq 'HASH', 'AsyncWatcher attached directly to handle');

my $pipe_w = _pipe_write($dbh);
my @timers;
my @payloads = ('101,CoroOne' . $NL . '102,CoroTwo' . $NL);
my $orig_add = $dbh->{AsyncWatcher}{on_add};
$dbh->{AsyncWatcher}{on_add} = sub {
    my ($fd, $mode, $cb) = @_;
    $orig_add->($fd, $mode, $cb);
    if (@payloads) {
        my $data = shift @payloads;
        push @timers, AnyEvent->timer(
            after => 0.03,
            cb    => sub { $pipe_w->syswrite($data); return; },
        );
    }
    return;
};

# 1. Cooperative drop-in fetchrow_array while background Coro runs
my $other_ran = 0;
my $c_query = Coro::async(sub {
    my $sth = $dbh->prepare('SELECT id, name FROM coro_test');
    $sth->execute();
    my @rows;
    while (my @r = $sth->fetchrow_array) {
        push @rows, \@r;
    }
    return \@rows;
});
my $c_bg = Coro::async(sub {
    Coro::AnyEvent::sleep(0.01);
    $other_ran = 1;
    return 'bg_ok';
});

my $rows = $c_query->join();
my $bg   = $c_bg->join();
is($bg, 'bg_ok', 'background Coro completed');
cmp_ok($other_ran, '==', 1, 'background Coro ran while DB query yielded');
is_deeply($rows, [ ['101', 'CoroOne'], ['102', 'CoroTwo'] ], 'drop-in fetchrow_array returned rows');

# 2. Cross-coroutine serialization on shared non-multiplexed $dbh via on_busy
@payloads = ('201,First' . $NL, '202,Second' . $NL);
my $c1 = Coro::async(sub {
    my $sth1 = $dbh->prepare('SELECT 1');
    $sth1->execute();
    my @r = $sth1->fetchrow_array;
    return \@r;
});
my $c2 = Coro::async(sub {
    Coro::AnyEvent::sleep(0.005);
    my $sth2 = $dbh->prepare('SELECT 2');
    $sth2->execute();
    my @r = $sth2->fetchrow_array;
    return \@r;
});

is_deeply($c1->join(), ['201', 'First'],  'Coro 1 completed serialized query');
is_deeply($c2->join(), ['202', 'Second'], 'Coro 2 serialized cleanly via on_busy');

# 3. execute_for_fetch drop-in under Coro
@payloads = ('1,ok' . $NL, '2,ok' . $NL);
my @bulk = (['x'], ['y']);
my $c_bulk = Coro::async(sub {
    my $sth = $dbh->prepare('INSERT INTO t VALUES (?)');
    return $sth->execute_for_fetch(sub { return shift @bulk; });
});
cmp_ok($c_bulk->join(), '==', 2, 'execute_for_fetch succeeded drop-in under Coro');
@{ (tied(%$dbh) || $dbh)->{mock_rows} } = ();

# 4. Real error propagation inside calling Coro fiber
@payloads = ('ERROR:coro constraint error' . $NL);
my $c_err = Coro::async(sub {
    my $sth = $dbh->prepare('INSERT INTO dup VALUES (1)');
    eval { $sth->execute(); 1; };
    return $@;
});
like($c_err->join(), qr/coro[ ]constraint[ ]error/msx, 'async DB error raised in calling Coro fiber');

# 5. Same-coroutine re-entrancy croaks instead of deadlocking
my $reentry_err = '';
my $prev_add    = $dbh->{AsyncWatcher}{on_add};
@payloads = ('299,ReentryDone' . $NL);
$dbh->{AsyncWatcher}{on_add} = sub {
    my ($fd, $mode, $cb) = @_;
    $prev_add->($fd, $mode, $cb);
    eval { $dbh->ping(); 1; };
    $reentry_err = $@;
    return;
};
my $c_reentry = Coro::async(sub {
    my $sth = $dbh->prepare('SELECT 299');
    $sth->execute();
    my @r = $sth->fetchrow_array;
    return \@r;
});
is_deeply($c_reentry->join(), ['299', 'ReentryDone'], 'original query completed after caught re-entrancy');
like($reentry_err, qr/Synchronous[ ]concurrency[ ]violation/msx, 'same-coroutine re-entrancy croaked');

@timers = ();
$dbh->{Async} = 0;
$dbh->disconnect();

done_testing();
