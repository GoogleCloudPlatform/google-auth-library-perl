# Alien::ONNXRuntime

Find or build ONNX Runtime C library for Perl.

## Usage

```perl
use Alien::ONNXRuntime;

my $cflags = Alien::ONNXRuntime->cflags;
my $libs   = Alien::ONNXRuntime->libs;
```

Or with `Inline`:

```perl
use Inline with => 'Alien::ONNXRuntime';
```

## License

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under the same terms as Perl itself.
