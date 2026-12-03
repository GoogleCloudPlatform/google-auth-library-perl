use strict;
use warnings;
use Test::More;
use IO::Handle;
use DBI;
BEGIN {
    if (!defined &DBI::is_wouldblock) {
        plan skip_all => 'DBI core non-blocking Async support not available';
    }
    DBI->import(':async');
}

{
    package MockSpannerAsyncOp;
    sub new {
        my ($class, %args) = @_;
        return bless \%args, $class;
    }
    sub fileno {
        my ($self) = @_;
        return fileno($self->{pipe_r});
    }
    sub poll_read {
        my ($self) = @_;
        my $buf = '';
        my $bytes = sysread($self->{pipe_r}, $buf, 4096);
        return undef unless defined $bytes && $bytes > 0;
        $self->{done} = 1;
        my @rows;
        for my $line (split /\n/, $buf) {
            next unless length $line;
            push @rows, [ split /,/, $line ];
        }
        return {
            metadata => {
                row_type => {
                    fields => [
                        { name => 'id' },
                        { name => 'name' },
                    ],
                },
            },
            rows => \@rows,
        };
    }
    sub poll_write { return 1; }
    sub is_done    { my ($self) = @_; return $self->{done} ? 1 : 0; }
}

{
    package MockSpannerAsyncTransport;
    sub new {
        my ($class, %args) = @_;
        return bless \%args, $class;
    }
    sub call_async {
        my ($self, $args) = @_;
        return MockSpannerAsyncOp->new(
            pipe_r => $self->{pipe_r},
            done   => 0,
            args   => $args,
        );
    }
}

{
    package MockSpannerAsyncClient;
    sub new {
        my ($class, %args) = @_;
        return bless \%args, $class;
    }
    sub transport { return $_[0]->{transport}; }
    sub create_session {
        my ($self, %params) = @_;
        return { name => $params{database} . '/sessions/async-sess-1' };
    }
}

pipe(my $r, my $w) or die 'Cannot create pipe: ' . $!;
$r->blocking(0);
$w->blocking(0);

my $transport = MockSpannerAsyncTransport->new(pipe_r => $r);
my $client    = MockSpannerAsyncClient->new(transport => $transport);

my %watcher_events;
my $watcher = {
    on_add => sub {
        my ($fd, $mode) = @_;
        push @{ $watcher_events{add} }, { fd => $fd, mode => $mode };
    },
    on_remove => sub {
        my ($fd) = @_;
        push @{ $watcher_events{remove} }, { fd => $fd };
    },
};

my $dbh = DBI->connect(
    'dbi:Spanner:project=async-proj;instance=inst1;database=db1',
    '', '',
    {
        RaiseError     => 1,
        PrintError     => 1,
        Async          => 1,
        AsyncWatcher   => $watcher,
        spanner_client => $client,
    }
);

ok($dbh, 'Connected to DBD::Spanner in Async mode');
cmp_ok($dbh->{Async}, '==', 1, 'Async flag is active');
cmp_ok($dbh->{AsyncMultiplex}, '==', 1, 'AsyncMultiplex is active by default');

my $sth1 = $dbh->prepare('SELECT id, name FROM spanner_stream_1');
my $rv1;
eval { $rv1 = $sth1->execute(); };
ok(!$@, 'Async execute() does not croak under RaiseError => 1');
is($rv1, '0E0', 'execute() returns 0E0 on async yield');
ok(DBI::is_wouldblock($sth1), 'DBI::is_wouldblock($sth1) is true while pending');
is($sth1->err, undef, 'would-block does not overload sth1->err');
cmp_ok($dbh->{AsyncWantRead}, '==', 1, 'AsyncWantRead active on dbh');

is(scalar @{ $watcher_events{add} || [] }, 1, 'on_add watcher callback triggered');
is($watcher_events{add}->[0]->{mode}, 'r', 'Watcher requested read mode');

# Multiplexed concurrent execute on second statement handle
my $sth2 = $dbh->prepare('SELECT id, name FROM spanner_stream_2');
my $rv2;
eval { $rv2 = $sth2->execute(); };
ok(!$@, 'Multiplexed concurrent execute() allowed while sth1 is pending');
is($rv2, '0E0', 'sth2 execute() returns 0E0');

# Fetch before data arrives returns undef while DBI::is_wouldblock($sth1) is true
my $premature = $sth1->fetch_async_row();
is($premature, undef, 'fetch_async_row() returns undef while pending (no truthy sentinel)');

# Simulate network payload arriving on pipe for sth1
$w->syswrite("301,SpannerOne\n302,SpannerTwo\n");
my $rc = $dbh->_async_read_ready();
cmp_ok($rc, '==', 1, '_async_read_ready() returns 1');

# Complete sth2 as well so all pending ops finish
$w->syswrite("401,StreamTwo\n");
$dbh->_async_read_ready();

cmp_ok($dbh->{AsyncWantRead}, '==', 0, 'AsyncWantRead cleared after all ops complete');
is(scalar @{ $watcher_events{remove} || [] }, 1, 'on_remove watcher callback triggered');

my $row1 = $sth1->fetch_async_row();
is_deeply($row1, ['301', 'SpannerOne'], 'fetch_async_row() returns first row');

SKIP: {
    skip 'fetch_async_hashref not supported in PurePerl', 2 if $DBI::PurePerl;
    my $hash2 = $sth1->fetch_async_hashref();
    ok($hash2, 'fetch_async_hashref() returned hashref');
    is_deeply($hash2, { id => '302', name => 'SpannerTwo' }, 'fetch_async_hashref() row matches');
}

is($sth1->fetch_async_row(), undef, 'fetch_async_row() returns undef on EOF');

# Verify _async_write_ready
$dbh->{AsyncWantWrite} = 1;
cmp_ok($dbh->_async_write_ready(), '==', 1, '_async_write_ready() returns 1');
cmp_ok($dbh->{AsyncWantWrite}, '==', 0, 'AsyncWantWrite cleared');

$dbh->{Async} = 0;
$dbh->disconnect();

done_testing();
