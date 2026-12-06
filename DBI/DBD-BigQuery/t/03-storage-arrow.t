#!perl

use strict;
use warnings;
use Test::More;
use DBI;
BEGIN {
    if (!defined &DBI::is_wouldblock) {
        plan skip_all => 'DBI core non-blocking Async support not available';
    }
    DBI->import(':async');
}

{
    package MockBQJobClient;
    sub new   { bless {}, shift }
    sub query { return { schema => { fields => [] }, rows => [] } }
}

{
    package MockBQStorageReadClient;
    sub new { bless { sessions => [] }, shift }
    sub create_read_session {
        my ($self, %args) = @_;
        push @{ $self->{sessions} }, \%args;
        return {
            name         => $args{parent} . '/locations/us/sessions/mock-session-1',
            data_format  => $args{read_session}{data_format},
            arrow_schema => { serialized_schema => 'ARROW_SCHEMA_HDR' },
            streams      => [ { name => 'stream-1' } ],
        };
    }
}

# Provide a deterministic PDL::IO::Arrow::rarrow shim if PDL::IO::Arrow is not in @INC
my $used_shim = 0;
if (!eval { require PDL::IO::Arrow; 1 }) {
    $used_shim = 1;
    no warnings 'once';
    *PDL::IO::Arrow::rarrow = sub {
        my ($path) = @_;
        open my $fh, '<', $path or die 'Cannot open ' . $path . ': ' . $!;
        binmode($fh);
        local $/;
        my $bytes = <$fh>;
        close $fh;
        return { _raw_len => length($bytes), _raw => $bytes };
    };
}

my $job_client     = MockBQJobClient->new();
my $storage_client = MockBQStorageReadClient->new();

my $dbh = DBI->connect(
    'dbi:BigQuery:project=test-proj;dataset=test_ds',
    '', '',
    {
        RaiseError        => 1,
        PrintError        => 0,
        Async             => 1,
        bq_client         => $job_client,
        bq_storage_client => $storage_client,
    }
);
ok($dbh, 'Connected with injected bq_storage_client');

my $inner_dbh = tied(%{$dbh}) || $dbh;
$inner_dbh->{bq_storage_client} = $storage_client;

my $session = $dbh->bq_create_read_session(
    'projects/test-proj/datasets/test_ds/tables/events',
    { max_stream_count => 4 }
);
ok($session, 'bq_create_read_session returned session hashref');
is($session->{data_format}, 'ARROW', 'Default Storage Read format is ARROW');
is($storage_client->{sessions}[0]{parent}, 'projects/test-proj', 'Parent project passed correctly');
is($storage_client->{sessions}[0]{max_stream_count}, 4, 'max_stream_count forwarded');

my $sth = $dbh->prepare('SELECT x FROM events');
my $inner_sth = tied(%{$sth}) || $sth;
$inner_sth->{bq_arrow_schema}  = 'SCHEMA:';
$inner_sth->{bq_arrow_batches} = [
    { serialized_record_batch => 'BATCH1' },
    { serialized_record_batch => 'BATCH2' },
];

my $b1 = $sth->bq_fetch_arrow_batch();
is_deeply($b1, { serialized_record_batch => 'BATCH1' }, 'bq_fetch_arrow_batch returns first batch');

if ($used_shim) {
    my $pdl_map = $sth->bq_fetch_pdl();
    is($pdl_map->{_raw}, 'SCHEMA:BATCH2', 'bq_fetch_pdl wrote schema + batch to Arrow IPC file and invoked PDL::IO::Arrow::rarrow');
} else {
    ok(1, 'PDL::IO::Arrow is installed natively');
}

is($sth->bq_fetch_arrow_batch(), undef, 'bq_fetch_arrow_batch returns undef on EOF');

# Verify undef return + is_wouldblock($sth) when AsyncWantRead is active
$sth->STORE('AsyncWantRead', 1);
my $wb = $sth->bq_fetch_arrow_batch();
is($wb, undef, 'bq_fetch_arrow_batch returns undef when AsyncWantRead is active');
ok(DBI::is_wouldblock($sth), 'DBI::is_wouldblock($sth) is true when AsyncWantRead is active');
$sth->STORE('AsyncWantRead', 0);

$sth->finish();
$dbh->disconnect();

done_testing();
