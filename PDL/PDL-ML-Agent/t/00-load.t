#!/usr/bin/env perl

use strict;
use warnings;
use Test::More tests => 5;

use_ok('PDL::ML::Agent');
use_ok('PDL::ML::Agent::ToolRegistry');
use_ok('PDL::ML::Agent::Context');
use_ok('PDL::ML::Agent::Loop');
use_ok('PDL::ML::Agent::Trace');
