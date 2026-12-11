package PDL::ML::Vision::Transforms;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';
use PDL::LiteF;

our $VERSION = '0.001';

our @EXPORT_OK = qw(
    compose
    to_tensor
    hwc_to_chw
    chw_to_hwc
    normalize
    center_crop
    resize_nearest
    imagenet_normalize
    clip_normalize
    siglip_normalize
);

sub compose {
    my (@steps) = @_;
    return sub {
        my ($img) = @_;
        for my $fn (@steps) {
            $img = $fn->($img);
        }
        return $img;
    };
}

# Converts uint8 [0..255] or numeric ndarray to float32 [0.0..1.0]
sub to_tensor {
    my ($img) = @_;
    croak 'PDL ndarray required' unless defined $img && ref($img) && $img->isa('PDL');
    my $f = $img->float;
    return ($img->type == byte || $f->max->sclr > 1.0) ? ($f / 255.0) : $f;
}

# PDL stores dims in column-major order: (C, W, H) <-> (W, H, C)
sub hwc_to_chw {
    my ($img) = @_;
    croak '3D ndarray (C, W, H) or (W, H, C) required' unless $img->ndims == 3;
    return $img->mv(2, 0)->sever;
}

sub chw_to_hwc {
    my ($img) = @_;
    croak '3D ndarray required' unless $img->ndims == 3;
    return $img->mv(0, 2)->sever;
}

# Expects (W, H, C) or (C, W, H) with channel_dim => 0 (default) or 2
sub normalize {
    my ($img, %opts) = @_;
    my $mean = $opts{mean} or croak 'mean arrayref required';
    my $std  = $opts{std}  or croak 'std arrayref required';
    my $cdim = exists $opts{channel_dim} ? $opts{channel_dim} : 0;

    my $f = $img->float->copy;
    my $m = float($mean);
    my $s = float($std);
    if ($cdim == 0) {
        return ($f - $m) / $s;
    }
    my $moved = $f->mv($cdim, 0);
    return (($moved - $m) / $s)->mv(0, $cdim)->sever;
}

sub imagenet_normalize {
    my ($img, %opts) = @_;
    return normalize(
        $img,
        mean => [ 0.485, 0.456, 0.406 ],
        std  => [ 0.229, 0.224, 0.225 ],
        %opts,
    );
}

sub clip_normalize {
    my ($img, %opts) = @_;
    return normalize(
        $img,
        mean => [ 0.48145466, 0.4578275, 0.40821073 ],
        std  => [ 0.26862954, 0.26130258, 0.27577711 ],
        %opts,
    );
}

sub siglip_normalize {
    my ($img, %opts) = @_;
    return normalize(
        $img,
        mean => [ 0.5, 0.5, 0.5 ],
        std  => [ 0.5, 0.5, 0.5 ],
        %opts,
    );
}

# Expects (C, W, H) ndarray
sub center_crop {
    my ($img, $crop_w, $crop_h) = @_;
    $crop_h //= $crop_w;
    croak '3D (C, W, H) ndarray required' unless $img->ndims == 3;
    croak 'positive crop dimensions required' unless $crop_w > 0 && $crop_h > 0;
    my ($c, $w, $h) = $img->dims;
    croak 'crop dimensions exceed image size' if $crop_w > $w || $crop_h > $h;
    my $x0 = int(($w - $crop_w) / 2);
    my $y0 = int(($h - $crop_h) / 2);
    return $img->slice(':', [$x0, $x0 + $crop_w - 1], [$y0, $y0 + $crop_h - 1])->sever;
}

# Nearest-neighbor resize for (C, W, H) ndarray
sub resize_nearest {
    my ($img, $new_w, $new_h) = @_;
    $new_h //= $new_w;
    croak '3D (C, W, H) ndarray required' unless $img->ndims == 3;
    croak 'positive resize dimensions required' unless $new_w > 0 && $new_h > 0;
    my ($c, $w, $h) = $img->dims;
    my $xs = (sequence(long, $new_w) * $w / $new_w)->long;
    my $ys = (sequence(long, $new_h) * $h / $new_h)->long;
    return $img->dice_axis(1, $xs)->dice_axis(2, $ys)->sever;
}

1;

__END__

=head1 NAME

PDL::ML::Vision::Transforms - Composable PDL image preprocessing transforms

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
