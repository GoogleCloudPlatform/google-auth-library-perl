use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::DuckDB;

alien_ok 'Alien::DuckDB';
ok defined(Alien::DuckDB->cflags), 'cflags is defined';
ok defined(Alien::DuckDB->libs),   'libs is defined';

my $inline = Alien::DuckDB->Inline('C');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{duckdb\.h}, 'Inline AUTO_INCLUDE includes header';

done_testing;
