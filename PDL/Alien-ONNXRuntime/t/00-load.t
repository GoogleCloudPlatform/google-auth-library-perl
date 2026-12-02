use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::ONNXRuntime;

alien_ok 'Alien::ONNXRuntime';
ok defined(Alien::ONNXRuntime->cflags), 'cflags is defined';
ok defined(Alien::ONNXRuntime->libs),   'libs is defined';

my $inline = Alien::ONNXRuntime->Inline('C');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{onnxruntime_c_api\.h}, 'Inline AUTO_INCLUDE includes header';

done_testing;
