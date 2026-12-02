use strict;
use warnings;
use Test::More;
use DBI;

{
    package MockDSClient;
    sub new {
        my ($class, %args) = @_;
        return bless { calls => [], %args }, $class;
    }
    sub run_query {
        my ($self, %req) = @_;
        push @{ $self->{calls} }, \%req;
        return {
            batch => {
                entity_results => [
                    {
                        entity => {
                            properties => {
                                description => { string_value  => 'Ship DBD::Datastore' },
                                priority    => { integer_value => 1 },
                            },
                        },
                    },
                    {
                        entity => {
                            properties => {
                                description => { string_value  => 'Write docs' },
                                priority    => { integer_value => 2 },
                            },
                        },
                    },
                ],
            },
        };
    }
}

my $client = MockDSClient->new();
my $dbh = DBI->connect(
    'dbi:Datastore:project=test-proj;namespace=prod;database=(default)',
    '', '',
    { RaiseError => 1, PrintError => 0, ds_client => $client }
);

ok($dbh, 'Connected to DBD::Datastore with mock client');
is($dbh->ping(), 1, 'ping() returns 1 on active handle');
is($dbh->{ds_project}, 'test-proj', 'DSN project parsed');
is($dbh->{ds_namespace}, 'prod', 'DSN namespace parsed');
is($dbh->{ds_database}, '(default)', 'DSN database parsed');
cmp_ok($dbh->{AsyncMultiplex}, '==', 1, 'AsyncMultiplex defaults to 1') if defined &DBI::is_wouldblock;

my $sth = $dbh->prepare('SELECT * FROM Task WHERE priority >= @1');
ok($sth, 'Prepared GQL statement handle');

my $rv = $sth->execute(1);
cmp_ok($rv, '==', 2, 'execute() returns row count 2');
is_deeply($sth->{NAME}, ['description', 'priority'], 'Statement NAME extracted from entity properties');
cmp_ok($sth->{NUM_OF_FIELDS}, '==', 2, 'NUM_OF_FIELDS is 2');

is_deeply($sth->fetchrow_arrayref(), ['Ship DBD::Datastore', 1], 'First row matches via fetchrow_arrayref');
is_deeply($sth->fetchrow_hashref(), { description => 'Write docs', priority => 2 }, 'Second row matches via fetchrow_hashref');
is($sth->fetchrow_arrayref(), undef, 'EOF returns undef');

is(scalar @{ $client->{calls} }, 1, 'run_query() invoked once');
is($client->{calls}[0]{project_id}, 'test-proj', 'project_id forwarded');
is($client->{calls}[0]{partition_id}{namespace_id}, 'prod', 'namespace_id forwarded');
is($client->{calls}[0]{gql_query}{positional_bindings}[0]{value}, 1, 'GQL positional binding forwarded');

ok($sth->finish(), 'finish() succeeds');
ok($dbh->disconnect(), 'disconnect() succeeds');
is($dbh->ping(), 0, 'ping() returns 0 after disconnect');

done_testing();
