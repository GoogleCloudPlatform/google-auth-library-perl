#!/usr/bin/env perl

use strict;
use warnings;
use Test::More tests => 4;

use_ok('PDL::ML::Transformers');
use_ok('PDL::ML::Transformers::AutoConfig');
use_ok('PDL::ML::Transformers::AutoTokenizer');
use_ok('PDL::ML::Transformers::AutoProcessor');
