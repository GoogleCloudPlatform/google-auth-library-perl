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
    package MockDSAsyncOp;
    sub new    { my ($class, %args) = @_; return bless \%args, $class; }
    sub fileno { my ($self) = @_; return fileno($self->{pipe_r}); }
    sub poll_read {
        my ($self) = @_;
        my $buf = '';
        my $bytes = sysread($self->{pipe_r}, $buf, 4096);
        return undef unless defined $bytes && $bytes > 0;
        $self->{done} = 1;
        my @results;
        for my $line (split /\n/, $buf) {
            next unless length $line;
            my ($desc, $prio) = split /,/, $line;
            push @results, {
                entity => {
                    properties => {
                        description => { string_value  => $desc },
                        priority    => { integer_value => $prio },
                    },
                },
            };
        }
        return { batch => { entity_results => \@results } };
    }
    sub is_done { my ($self) = @_; return $self->{done} ? 1 : 0; }
}

{
    package MockDSAsyncClient;
    sub new { my ($class, %args) = @_; return bless \%args, $class; }
    sub run_query_async {
        my ($self, %req) = @_;
        return MockDSAsyncOp->new(pipe_r => $self->{pipe_r}, done => 0, req => \%req);
    }
}

pipe(my $r, my $w) or die 'Cannot create pipe: ' . $!;
$r->blocking(0);
$w->blocking(0);

my %events;
my $watcher = {
    on_add    => sub { my ($fd, $mode) = @_; push @{ $events{add} }, { fd => $fd, mode => $mode }; },
    on_remove => sub { my ($fd) = @_; push @{ $events{remove} }, { fd => $fd }; },
};

my $dbh = DBI->connect(
    'dbi:Datastore:project=async-proj',
    '', '',
    {
        RaiseError   => 1,
        PrintError   => 0,
        Async        => 1,
        AsyncWatcher => $watcher,
        ds_client    => MockDSAsyncClient->new(pipe_r => $r),
    }
);

ok($dbh, 'Connected to DBD::Datastore in Async mode');
my $sth = $dbh->prepare('SELECT * FROM Task');
my $rv;
eval { $rv = $sth->execute(); };
ok(!$@, 'Async execute() does not croak under RaiseError => 1');
is($rv, '0E0', 'execute() returns 0E0 on async yield');
ok(DBI::is_wouldblock($sth), 'DBI::is_wouldblock($sth) is true while pending');
is($sth->err, undef, 'would-block does not overload sth->err');
cmp_ok($dbh->{AsyncWantRead}, '==', 1, 'AsyncWantRead active');
is(scalar @{ $events{add} || [] }, 1, 'on_add watcher triggered');

$w->syswrite("TaskA,1\nTaskB,2\n");
cmp_ok($dbh->_async_read_ready(), '==', 1, '_async_read_ready() returns 1');
cmp_ok($dbh->{AsyncWantRead}, '==', 0, 'AsyncWantRead cleared');
is(scalar @{ $events{remove} || [] }, 1, 'on_remove watcher triggered');

is_deeply($sth->fetch_async_row(), ['TaskA', '1'], 'First async row matches');
is_deeply($sth->fetch_async_row(), ['TaskB', '2'], 'Second async row matches');
is($sth->fetch_async_row(), undef, 'EOF returns undef');

$dbh->{Async} = 0;
$dbh->disconnect();
done_testing();
