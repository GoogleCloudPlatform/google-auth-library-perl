use strict;
use warnings;
use Test::More;
use DBI;

{
    package MockBQClient;
    sub new {
        my ($class, %args) = @_;
        return bless { calls => [], %args }, $class;
    }
    sub query {
        my ($self, %params) = @_;
        push @{ $self->{calls} }, \%params;
        return {
            job_complete => 1,
            schema       => {
                fields => [
                    { name => 'id',   type => 'INT64' },
                    { name => 'name', type => 'STRING' },
                ],
            },
            rows => [
                { f => [ { v => '1' }, { v => 'alpha' } ] },
                { f => [ { v => '2' }, { v => 'beta' } ] },
            ],
        };
    }
}

my $mock_client = MockBQClient->new();

my $dbh = DBI->connect(
    'dbi:BigQuery:project=test-proj;dataset=test_ds;location=US',
    '', '',
    {
        RaiseError => 1,
        PrintError => 0,
        bq_client  => $mock_client,
    }
);

ok($dbh, 'Connected to DBD::BigQuery with mock client');
is($dbh->ping(), 1, 'ping() returns 1 on active handle');
is($dbh->{bq_project}, 'test-proj', 'DSN project parsed');
is($dbh->{bq_dataset}, 'test_ds', 'DSN dataset parsed');
is($dbh->{bq_location}, 'US', 'DSN location parsed');
cmp_ok($dbh->{AsyncMultiplex}, '==', 1, 'AsyncMultiplex defaults to 1 for gRPC HTTP/2') if defined &DBI::is_wouldblock;

my $sth = $dbh->prepare('SELECT id, name FROM test_table WHERE id > ?');
ok($sth, 'Prepared statement handle');

my $rv = $sth->execute(0);
cmp_ok($rv, '==', 2, 'Synchronous execute() returns row count 2');
is_deeply($sth->{NAME}, ['id', 'name'], 'Statement NAME populated from BigQuery schema');
cmp_ok($sth->{NUM_OF_FIELDS}, '==', 2, 'NUM_OF_FIELDS is 2');

my $row1 = $sth->fetchrow_arrayref();
is_deeply($row1, ['1', 'alpha'], 'First row matches via fetchrow_arrayref');

my $row2 = $sth->fetchrow_hashref();
is_deeply($row2, { id => '2', name => 'beta' }, 'Second row matches via fetchrow_hashref');

my $eof = $sth->fetchrow_arrayref();
is($eof, undef, 'EOF returns undef');

is(scalar @{ $mock_client->{calls} }, 1, 'Client query() invoked once');
is($mock_client->{calls}->[0]->{project_id}, 'test-proj', 'project_id passed to client');
is($mock_client->{calls}->[0]->{query_request}->{parameter_mode}, 'POSITIONAL', 'Bind params passed as POSITIONAL');

ok($sth->finish(), 'finish() succeeds');
ok($dbh->disconnect(), 'disconnect() succeeds');
is($dbh->ping(), 0, 'ping() returns 0 after disconnect');

done_testing();
