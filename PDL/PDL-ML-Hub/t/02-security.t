use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PDL::ML::Hub;

my $dir = tempdir(CLEANUP => 1);
my $hub = PDL::ML::Hub->new(cache_dir => $dir);

my @bad_uris = (
    'gs://bucket/../../../etc/passwd',
    'hf://org/repo@../file.bin',
    'kaggle://a/b/c/d/../../evil.bin',
    "gs://bucket/foo\\bar",
    "gs://bucket/foo\0bar",
);

for my $uri (@bad_uris) {
    eval { $hub->cache_path($uri) };
    like($@, qr/traversal|invalid|NUL|backslash/i, "rejects malicious URI");
}

done_testing;
