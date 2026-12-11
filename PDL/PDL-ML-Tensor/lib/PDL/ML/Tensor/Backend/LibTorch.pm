package PDL::ML::Tensor::Backend::LibTorch;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);

our $VERSION = '0.001';

sub name { 'libtorch' }

sub _has_xs {
    local $@;
    return eval { require PDL::ML::Tensor::Backend::LibTorch::XS; 1 } ? 1 : 0;
}

sub is_available {
    return _has_xs();
}

sub supports_device {
    my ($class, $device) = @_;
    return $device =~ /^(?:cpu|cuda(?::\d+)?|mps|rocm(?::\d+)?)$/ ? 1 : 0;
}

sub from_pdl {
    my ($class, @args) = @_;
    croak 'PDL::ML::Tensor::Backend::LibTorch requires PDL::ML::Tensor::Backend::LibTorch::XS (build with Alien::LibTorch)'
        unless _has_xs();
    return PDL::ML::Tensor::Backend::LibTorch::XS->from_pdl(@args);
}

1;

__END__

=head1 NAME

PDL::ML::Tensor::Backend::LibTorch - Optional LibTorch (CUDA/MPS/ROCm) backend slot for PDL::ML::Tensor

=head1 DESCRIPTION

Adapter slot for C<at::Tensor> device-resident GPU execution (CUDA on NVIDIA
Jetson/datacenter GPUs, MPS on Apple Silicon, ROCm on AMD) backed by
L<Alien::LibTorch>. When the native XS extension is not installed,
C<is_available()> returns false so L<PDL::ML::Tensor> falls back cleanly or
reports a clear diagnostic when a GPU device is requested.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
