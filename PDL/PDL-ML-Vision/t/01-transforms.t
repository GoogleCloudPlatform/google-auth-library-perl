#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::Vision;
use PDL::ML::Vision::Transforms qw(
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

subtest 'to_tensor byte scaling and layout round-trip' => sub {
    my $img = zeroes(byte, 8, 8, 3) + 255;
    my $t   = to_tensor($img);
    ok(abs($t->max->sclr - 1.0) < 1e-5, 'scaled 255 to 1.0');

    # Dark byte image (max == 1) must still scale by 1/255
    my $dark = ones(byte, 3, 4, 4);
    my $td   = to_tensor($dark);
    ok(abs($td->at(0, 0, 0) - (1.0 / 255.0)) < 1e-5, 'dark byte image (max=1) scaled to 1/255');

    # Already-normalized float [0..1] stays unchanged
    my $flt = ones(float, 3, 2, 2) * 0.5;
    ok(abs(to_tensor($flt)->at(0, 0, 0) - 0.5) < 1e-5, 'float [0..1] preserved');

    # Layout value preservation
    my $ramp = sequence(float, 4, 5, 3);
    my $chw  = hwc_to_chw($ramp);
    is_deeply([ $chw->dims ], [ 3, 4, 5 ], 'hwc_to_chw dims (C, W, H)');
    is($chw->at(2, 1, 3), $ramp->at(1, 3, 2), 'hwc_to_chw pixel value matches');
    my $hwc = chw_to_hwc($chw);
    is_deeply([ $hwc->dims ], [ 4, 5, 3 ], 'chw_to_hwc round-trip dims');
    ok(abs(($hwc - $ramp)->abs->max->sclr) < 1e-6, 'chw_to_hwc round-trip values exact');

    eval { to_tensor('not-a-pdl') };
    like($@, qr/PDL ndarray required/, 'to_tensor croaks on non-PDL');
    eval { hwc_to_chw(zeroes(float, 4, 4)) };
    like($@, qr/3D ndarray/, 'hwc_to_chw croaks on 2D ndarray');
};

subtest 'resize_nearest, center_crop pixel values, and compose' => sub {
    # Coordinate ramp: channel 0 encodes x, channel 1 encodes y
    my $grid = zeroes(float, 2, 4, 4);
    $grid->slice('(0),:,:') .= sequence(float, 4)->dummy(1, 4);
    $grid->slice('(1),:,:') .= sequence(float, 4)->dummy(0, 4);

    my $crop = center_crop($grid, 2, 2);
    is_deeply([ $crop->dims ], [ 2, 2, 2 ], 'center_crop dims');
    is($crop->at(0, 0, 0), 1, 'center_crop x0 == 1');
    is($crop->at(1, 1, 1), 2, 'center_crop y1 == 2');

    my $up = resize_nearest($grid, 8, 8);
    is_deeply([ $up->dims ], [ 2, 8, 8 ], 'resize_nearest dims');
    is($up->at(0, 0, 0), 0, 'nearest top-left x == 0');
    is($up->at(0, 7, 7), 3, 'nearest bottom-right x == 3');

    my $img = zeroes(byte, 3, 16, 16) + 128;
    my $pipe = compose(
        sub { to_tensor($_[0]) },
        sub { resize_nearest($_[0], 10, 10) },
        sub { center_crop($_[0], 6, 6) },
        sub { siglip_normalize($_[0]) },
    );
    my $out = $pipe->($img);
    is_deeply([ $out->dims ], [ 3, 6, 6 ], 'composed output dims (3, 6, 6)');
    ok(abs($out->avg->sclr) < 0.05, 'siglip normalized mid-gray near 0');

    eval { center_crop($grid, 5, 5) };
    like($@, qr/exceed image size/, 'crop larger than image croaks');
    eval { center_crop($grid, 0, 2) };
    like($@, qr/positive crop dimensions/, 'zero crop croaks');
    eval { resize_nearest($grid, 0, 4) };
    like($@, qr/positive resize dimensions/, 'zero resize croaks');
};

subtest 'imagenet, clip, and channel_dim => 2 normalization' => sub {
    my $img = ones(float, 3, 4, 4);
    my $n   = imagenet_normalize($img);
    is_deeply([ $n->dims ], [ 3, 4, 4 ], 'imagenet preserves dims');
    ok($n->max->sclr > 2.0, 'imagenet normalized values in expected range');

    my $c = clip_normalize($img);
    is_deeply([ $c->dims ], [ 3, 4, 4 ], 'clip preserves dims');
    ok(abs($c->at(0, 0, 0) - ((1.0 - 0.48145466) / 0.26862954)) < 1e-4, 'clip channel 0 exact');

    my $hwc = ones(float, 4, 4, 3);
    my $nh  = normalize($hwc, mean => [0.5, 0.5, 0.5], std => [0.5, 0.5, 0.5], channel_dim => 2);
    is_deeply([ $nh->dims ], [ 4, 4, 3 ], 'channel_dim => 2 preserves HWC dims');
    ok(abs($nh->at(0, 0, 0) - 1.0) < 1e-5, 'channel_dim => 2 normalized value exact');
};

subtest 'pluggable vision backend registry (OpenCV slot)' => sub {
    my @backends = PDL::ML::Vision->backends;
    ok((grep { $_ eq 'pdl' } @backends), 'pdl backend is always available');
    is(PDL::ML::Vision->backend('pdl'), 'PDL::ML::Vision::Transforms', 'explicit pdl backend resolves');
    ok(PDL::ML::Vision->register_backend('custom_cv', 'PDL::ML::Vision::Transforms'), 'register_backend succeeds');
    is(PDL::ML::Vision->backend('custom_cv'), 'PDL::ML::Vision::Transforms', 'registered backend resolves');

    eval { PDL::ML::Vision->backend('nonexistent') };
    like($@, qr/Unknown vision backend/, 'unknown backend croaks');
};

done_testing();
