# PDL::ML::Profile

Pure-Perl MACs/FLOPs, parameter count, and memory footprint profiler for
`PDL::ML` and `PDL::IO` models (a Perl/PDL analog to `torchprofile`).

## Synopsis

```perl
use PDL::ML::Profile qw(profile_linear profile_conv2d profile_attention format_summary);

my $lin  = profile_linear(batch => 1, seq_len => 512, in_features => 4096, out_features => 4096);
my $attn = profile_attention(batch => 1, seq_len => 512, num_heads => 32, head_dim => 128);
print format_summary($lin), "\n";
```
