use strict;
use warnings;
use Test::More;
use DBI;

{
    package MockBTClient;
    sub new {
        my ($class, %args) = @_;
        return bless { calls => [], %args }, $class;
    }
    sub execute_query {
        my ($self, %req) = @_;
        push @{ $self->{calls} }, \%req;
        return {
            metadata => {
                proto_schema => {
                    columns => [
                        { name => '_key' },
                        { name => 'val' },
                    ],
                },
            },
            rows => [
                { values => ['row-1', 'alpha'] },
                { values => ['row-2', 'beta'] },
            ],
        };
    }
}

my $client = MockBTClient->new();
my $dbh = DBI->connect(
    'dbi:Bigtable:project=test-proj;instance=test-inst;app_profile=default',
    '', '',
    { RaiseError => 1, PrintError => 0, bt_client => $client }
);

ok($dbh, 'Connected to DBD::Bigtable with mock client');
is($dbh->ping(), 1, 'ping() returns 1 on active handle');
is($dbh->{bt_instance_name}, 'projects/test-proj/instances/test-inst', 'DSN expanded to full instance path');
is($dbh->{bt_app_profile}, 'default', 'DSN app_profile parsed');
cmp_ok($dbh->{AsyncMultiplex}, '==', 1, 'AsyncMultiplex defaults to 1') if defined &DBI::is_wouldblock;

my $sth = $dbh->prepare('SELECT _key, val FROM my_table WHERE _key > @p1');
ok($sth, 'Prepared statement handle');

my $rv = $sth->execute('row-0');
cmp_ok($rv, '==', 2, 'execute() returns row count 2');
is_deeply($sth->{NAME}, ['_key', 'val'], 'Statement NAME populated from Bigtable schema');
cmp_ok($sth->{NUM_OF_FIELDS}, '==', 2, 'NUM_OF_FIELDS is 2');

is_deeply($sth->fetchrow_arrayref(), ['row-1', 'alpha'], 'First row matches via fetchrow_arrayref');
is_deeply($sth->fetchrow_hashref(), { _key => 'row-2', val => 'beta' }, 'Second row matches via fetchrow_hashref');
is($sth->fetchrow_arrayref(), undef, 'EOF returns undef');

is(scalar @{ $client->{calls} }, 1, 'execute_query() invoked once');
is($client->{calls}[0]{instance_name}, 'projects/test-proj/instances/test-inst', 'instance_name forwarded');
is($client->{calls}[0]{app_profile_id}, 'default', 'app_profile_id forwarded');
is($client->{calls}[0]{params}{p1}, 'row-0', 'Bind param forwarded as p1');

ok($sth->finish(), 'finish() succeeds');
ok($dbh->disconnect(), 'disconnect() succeeds');
is($dbh->ping(), 0, 'ping() returns 0 after disconnect');

done_testing();
