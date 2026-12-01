package Alien::DuckDB;

use strict;
use warnings;
use base qw(Alien::Base);

our $VERSION = '0.011';

sub Inline {
  my ($class, $lang) = @_;
  return unless defined $lang && $lang =~ /^(?:C|CPP|C\+\+|Pdlpp)$/i;
  return {
    AUTO_INCLUDE => '#include <duckdb.h>',
    INC          => $class->cflags,
    LIBS         => $class->libs,
  };
}

1;

__END__

=head1 NAME

Alien::DuckDB - Find or build the DuckDB C library for Perl

=head1 SYNOPSIS

    use Alien::DuckDB;

    my $cflags = Alien::DuckDB->cflags;
    my $libs   = Alien::DuckDB->libs;

    # With ExtUtils::MakeMaker:
    use ExtUtils::MakeMaker;
    WriteMakefile(
        NAME => 'My::Binding',
        INC  => Alien::DuckDB->cflags,
        LIBS => [ Alien::DuckDB->libs ],
    );

    # With Inline::C / Inline::CPP:
    use Inline with => 'Alien::DuckDB';

=head1 DESCRIPTION

C<Alien::DuckDB> discovers a system installation of C<duckdb> (via
C<pkg-config>, standard system paths, or Homebrew on macOS) and exposes
its compiler and linker flags through the standard L<Alien::Base>
interface.

=head1 INLINE SUPPORT

This module implements C<Inline> returning C<AUTO_INCLUDE>
(C<< #include <duckdb.h> >>), C<INC>, and C<LIBS> for use with
L<Inline::C>, L<Inline::CPP>, and L<Inline::Pdlpp>.

=head1 TUTORIAL

    perl -MAlien::DuckDB -e 'print "cflags: ", Alien::DuckDB->cflags, "\nlibs:   ", Alien::DuckDB->libs, "\n"'

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
