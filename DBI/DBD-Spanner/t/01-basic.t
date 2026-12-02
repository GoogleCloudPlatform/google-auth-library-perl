use strict;
use warnings;
use Test::More;
use DBI;

{
    package MockSpannerTransport;
    sub new {
        my ($class) = @_;
        return bless { calls => [] }, $class;
    }
    sub call {
        my ($self, $args) = @_;
        push @{ $self->{calls} }, $args;
        return {
            metadata => {
                row_type => {
                    fields => [
                        { name => 'id' },
                        { name => 'name' },
                    ],
                },
            },
            rows => [
                ['10', 'spanner-alpha'],
                ['20', 'spanner-beta'],
            ],
        };
    }
}

{
    package MockSpannerClient;
    sub new {
        my ($class, %args) = @_;
        return bless { session_calls => [], %args }, $class;
    }
    sub transport { return $_[0]->{transport}; }
    sub create_session {
        my ($self, %params) = @_;
        push @{ $self->{session_calls} }, \%params;
        return { name => $params{database} . '/sessions/sess-1' };
    }
}

my $transport = MockSpannerTransport->new();
my $client    = MockSpannerClient->new(transport => $transport);

my $dbh = DBI->connect(
    'dbi:Spanner:project=my-proj;instance=my-inst;database=my-db',
    '', '',
    {
        RaiseError     => 1,
        PrintError     => 0,
        spanner_client => $client,
    }
);

ok($dbh, 'Connected to DBD::Spanner with mock client');
is($dbh->ping(), 1, 'ping() returns 1 on active handle');
is(
    $dbh->{spanner_database},
    'projects/my-proj/instances/my-inst/databases/my-db',
    'DSN expanded to full Spanner database path'
);
is(
    $dbh->{spanner_session},
    'projects/my-proj/instances/my-inst/databases/my-db/sessions/sess-1',
    'create_session() invoked and session stored'
);
cmp_ok($dbh->{AsyncMultiplex}, '==', 1, 'AsyncMultiplex defaults to 1 for gRPC HTTP/2') if defined &DBI::is_wouldblock;

my $sth = $dbh->prepare('SELECT id, name FROM users WHERE id = @p1');
ok($sth, 'Prepared statement handle');

my $rv = $sth->execute('10');
cmp_ok($rv, '==', 2, 'Synchronous execute() returns row count 2');
is_deeply($sth->{NAME}, ['id', 'name'], 'Statement NAME populated from Spanner metadata');
cmp_ok($sth->{NUM_OF_FIELDS}, '==', 2, 'NUM_OF_FIELDS is 2');

my $row1 = $sth->fetchrow_arrayref();
is_deeply($row1, ['10', 'spanner-alpha'], 'First row matches via fetchrow_arrayref');

my $row2 = $sth->fetchrow_hashref();
is_deeply($row2, { id => '20', name => 'spanner-beta' }, 'Second row matches via fetchrow_hashref');

is($sth->fetchrow_arrayref(), undef, 'EOF returns undef');
is(scalar @{ $transport->{calls} }, 1, 'Transport call() invoked once');
is($transport->{calls}->[0]->{method}, 'ExecuteSql', 'ExecuteSql gRPC method invoked');

ok($sth->finish(), 'finish() succeeds');
ok($dbh->disconnect(), 'disconnect() succeeds');
is($dbh->ping(), 0, 'ping() returns 0 after disconnect');

done_testing();
