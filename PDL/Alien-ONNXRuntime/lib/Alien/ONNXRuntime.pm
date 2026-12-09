package Alien::ONNXRuntime;

use strict;
use warnings;
use base qw(Alien::Base);

our $VERSION = '0.013';

sub Inline {
  my ($class, $lang) = @_;
  return unless defined $lang && $lang =~ /^(?:C|CPP|C\+\+|Pdlpp)$/i;
  return {
    AUTO_INCLUDE => '#include <onnxruntime_c_api.h>',
    INC          => $class->cflags,
    LIBS         => $class->libs,
  };
}

1;

__END__

=head1 NAME

Alien::ONNXRuntime - Find or build ONNX Runtime C library for Perl

=head1 SYNOPSIS

    use Alien::ONNXRuntime;

    my $cflags = Alien::ONNXRuntime->cflags;
    my $libs   = Alien::ONNXRuntime->libs;

    # With ExtUtils::MakeMaker:
    use ExtUtils::MakeMaker;
    WriteMakefile(
        NAME => 'My::Binding',
        INC  => Alien::ONNXRuntime->cflags,
        LIBS => [ Alien::ONNXRuntime->libs ],
    );

    # With Inline::C / Inline::CPP:
    use Inline with => 'Alien::ONNXRuntime';

=head1 DESCRIPTION

C<Alien::ONNXRuntime> discovers a system installation of C<onnxruntime> (via
C<pkg-config>, standard system paths, or Homebrew on macOS) and exposes
its compiler and linker flags through the standard L<Alien::Base>
interface.

=head1 INLINE SUPPORT

This module implements C<Inline> returning C<AUTO_INCLUDE>
(C<< #include <onnxruntime_c_api.h> >>), C<INC>, and C<LIBS> for use with
L<Inline::C>, L<Inline::CPP>, and L<Inline::Pdlpp>.

=head1 TUTORIAL

    perl -MAlien::ONNXRuntime -e 'print "cflags: ", Alien::ONNXRuntime->cflags, "\nlibs:   ", Alien::ONNXRuntime->libs, "\n"'

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
