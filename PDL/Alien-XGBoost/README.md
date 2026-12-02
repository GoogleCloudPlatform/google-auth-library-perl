# Alien::XGBoost

Find or build XGBoost C library for Perl.

## Usage

```perl
use Alien::XGBoost;

my $cflags = Alien::XGBoost->cflags;
my $libs   = Alien::XGBoost->libs;
```

Or with `Inline`:

```perl
use Inline with => 'Alien::XGBoost';
```

## License

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under the same terms as Perl itself.
