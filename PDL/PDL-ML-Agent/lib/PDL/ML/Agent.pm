package PDL::ML::Agent;

use 5.016;
use strict;
use warnings;
use PDL::ML::Agent::ToolRegistry;
use PDL::ML::Agent::Context;
use PDL::ML::Agent::Loop;
use PDL::ML::Agent::Trace;

our $VERSION = '0.001';

1;

__END__

=head1 NAME

PDL::ML::Agent - Pure-Perl agent runtime (turn loop, tools, context, tracing) for PDL::ML

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
