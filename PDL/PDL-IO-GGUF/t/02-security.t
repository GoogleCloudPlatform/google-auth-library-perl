use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);
use PDL::IO::GGUF qw(rgguf gguf_header);

# 1. Huge kv_count
{
    my ($fh, $path) = tempfile(SUFFIX => '.gguf', UNLINK => 1);
    binmode $fh;
    print $fh 'GGUF' . pack('L<Q<Q<', 3, 0, 999_999_999);
    close $fh;
    eval { gguf_header($path) };
    like($@, qr/kv_count|exceeds/i, 'rejects huge kv_count');
}

# 2. Huge tensor_count
{
    my ($fh, $path) = tempfile(SUFFIX => '.gguf', UNLINK => 1);
    binmode $fh;
    print $fh 'GGUF' . pack('L<Q<Q<', 3, 999_999_999, 0);
    close $fh;
    eval { gguf_header($path) };
    like($@, qr/tensor_count|exceeds/i, 'rejects huge tensor_count');
}

# 3. Out-of-bounds tensor offset
{
    my ($fh, $path) = tempfile(SUFFIX => '.gguf', UNLINK => 1);
    binmode $fh;
    print $fh 'GGUF' . pack('L<Q<Q<', 3, 1, 0);
    print $fh pack('Q<', 1) . 'a';
    print $fh pack('L<Q<L<Q<', 1, 2, 0, 999_999);
    close $fh;
    eval { rgguf($path) };
    like($@, qr/offset|exceeds/i, 'rejects out-of-bounds tensor offset');
}

# 4. Truncated tensor payload
{
    my ($fh, $path) = tempfile(SUFFIX => '.gguf', UNLINK => 1);
    binmode $fh;
    print $fh 'GGUF' . pack('L<Q<Q<', 3, 1, 0);
    print $fh pack('Q<', 1) . 'a';
    print $fh pack('L<Q<L<Q<', 1, 100, 0, 0);
    print $fh "\0" x 32;
    close $fh;
    eval { rgguf($path) };
    like($@, qr/exceeds|EOF/i, 'rejects truncated tensor payload');
}

done_testing;
