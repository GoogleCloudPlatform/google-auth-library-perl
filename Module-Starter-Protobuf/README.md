# Module::Starter::Protobuf

Code generation scaffolding (`protobuf-starter`) and `Module::Starter` plugin
(`Module::Starter::Protobuf`) for generating `Moo` + `Type::Tiny` Google Cloud
gRPC and REST Perl SDKs from `.proto` service definitions.

## Prerequisites

- **Perl 5.8.3+**
- **For code generation:** `protoc` (Protocol Buffers compiler) and
  `protoc-gen-perl-pb` (installed by the [`Protobuf`](https://metacpan.org/release/Protobuf)
  distribution).

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl perl-modules cpanminus make protobuf-compiler
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y dnf-plugins-core epel-release
sudo dnf config-manager --set-enabled crb 2>/dev/null || true
sudo dnf install --enablerepo=epel -y perl perl-core perl-App-cpanminus \
                 perl-LWP-Protocol-https make protobuf-compiler
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`), then:
```bash
brew install perl cpanm protobuf
```

#### Windows (`choco`)
```cmd
choco install strawberryperl protoc
```

## Installation

### From CPAN
```bash
cpanm Module::Starter::Protobuf
```

### From Source
From the `Module-Starter-Protobuf/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```
*(On Windows with Strawberry Perl use `gmake`.)*

## Usage

```bash
protobuf-starter \
  --module=Google::Cloud::Dataproc::V1 \
  --protos="${PROTO_ROOT}/google/cloud/dataproc/v1/clusters.proto" \
  --import-path="${PROTO_ROOT}" \
  --grpc-target="dataproc.googleapis.com:443" \
  --dir=./Google-Cloud-Dataproc-V1
```

## Documentation & Support

- **Perldoc:** `perldoc Module::Starter::Protobuf`
- **MetaCPAN:** <https://metacpan.org/release/Module-Starter-Protobuf>
- **Issues:** <https://github.com/GoogleCloudPlatform/google-auth-library-perl/issues>

## Contributing & Security

- **Contributing:** See [CONTRIBUTING.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/CONTRIBUTING.md).
- **Security:** See [SECURITY.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/SECURITY.md) or report vulnerabilities via the [Google Vulnerability Reward Program](https://bughunters.google.com/).

## License

Copyright 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later). See [LICENSE](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/Module-Starter-Protobuf/LICENSE).
