# Google::Api::Common

Core HTTP/REST client base, JSON helpers, and pluggable transport layer for
Google Cloud Perl SDKs.

## Features

- **`Google::Cloud::ClientBase`** & **`Google::Cloud::ClientBase::Stream`**:
  Payload serialization (`json` and `protobuf` wire formats) and asynchronous
  streaming wrappers.
- **`Google::Cloud::REST::Client`**: Retry-aware JSON/REST client built on
  `Future` and `Google::Cloud::ClientBase`.
- **`Google::Cloud::Transport::Adapter::HTTPTiny`** *(default)*: Zero-XS
  HTTP/1.1 transport built on Perl core `HTTP::Tiny`.
- **Optional transport adapters**:
  - `Google::Cloud::Transport::Adapter::LWP` (`LWP::UserAgent`)
  - `Google::Cloud::Transport::Adapter::NetCurl` (`Net::Curl`)
  - `Google::Cloud::Transport::Adapter::Nghttp2` (`AnyEvent` + `Net::HTTP2::nghttp2`)
- **`Google::Api::Common::JSON`**: Uses `Cpanel::JSON::XS` when installed and
  falls back to Perl core `JSON::PP`.
- **Bundled common `googleapis` schemas**: `Google::Api::*`,
  `Google::Longrunning::*`, `Google::Rpc::*`, and `Google::Type::*`.

## Prerequisites

- **Perl 5.8.3+**
- **`Protobuf`** (see [Protobuf/README.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/Protobuf/README.md) for `Protobuf` build prerequisites)

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl perl-modules cpanminus make
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y perl perl-core perl-App-cpanminus \
                    perl-LWP-Protocol-https make
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`), then:
```bash
brew install perl cpanm
```

#### Windows (`choco`)
```cmd
choco install strawberryperl
```

## Installation

### From CPAN
```bash
cpanm Google::Api::Common
```

### From Source
From the `Google-Api-Common/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```
*(On Windows with Strawberry Perl use `gmake`.)*

## Usage

```perl
use Google::Api::Common::JSON qw(encode_json decode_json);
use Google::Cloud::Transport::Adapter::HTTPTiny;

my $transport = Google::Cloud::Transport::Adapter::HTTPTiny->new();
my $json      = encode_json({ hello => 'world' });
```

## Documentation & Support

- **Perldoc:** `perldoc Google::Api::Common`
- **MetaCPAN:** <https://metacpan.org/release/Google-Api-Common>
- **Issues:** <https://github.com/GoogleCloudPlatform/google-auth-library-perl/issues>

## Contributing & Security

- **Contributing:** See [CONTRIBUTING.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/CONTRIBUTING.md).
- **Security:** See [SECURITY.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/SECURITY.md) or report vulnerabilities via the [Google Vulnerability Reward Program](https://bughunters.google.com/).

## License

Copyright 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later). See [LICENSE](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/Google-Api-Common/LICENSE).
