#!/usr/bin/env perl

use strict;
use warnings;
use Test::More tests => 3;

use_ok('PDL::ML::Tensor');
use_ok('PDL::ML::Tensor::Backend::CPU');
use_ok('PDL::ML::Tensor::Backend::LibTorch');
