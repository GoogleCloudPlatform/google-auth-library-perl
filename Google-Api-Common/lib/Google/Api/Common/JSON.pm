package Google::Api::Common::JSON;

use strict;
use warnings;
use Exporter 'import';

our $VERSION   = '0.061';
our @EXPORT_OK = qw(encode_json decode_json new_json is_bool);

my $JSON_CLASS = eval { require Cpanel::JSON::XS; 'Cpanel::JSON::XS' }
              || eval { require JSON::XS; 'JSON::XS' }
              || do  { require JSON::PP; 'JSON::PP' };

sub json_class { return $JSON_CLASS; }

sub new_json {
    return $JSON_CLASS->new;
}

sub encode_json {
    my ($data) = @_;
    return $JSON_CLASS->new->utf8->encode($data);
}

sub decode_json {
    my ($bytes) = @_;
    return $JSON_CLASS->new->utf8->decode($bytes);
}

sub is_bool {
    my ($val) = @_;
    return $JSON_CLASS->can('is_bool') ? $JSON_CLASS->is_bool($val) : JSON::PP::is_bool($val);
}

1;

__END__

=head1 NAME

Google::Api::Common::JSON - Lightweight JSON backend selector (Cpanel::JSON::XS / JSON::XS / JSON::PP)

=head1 DESCRIPTION

Selects C<Cpanel::JSON::XS> if installed, falling back to C<JSON::XS> and then
Perl core C<JSON::PP>, without requiring C<JSON::MaybeXS>.

=cut
