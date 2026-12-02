package DBD::Spanner;

use strict;
use warnings;
use DBI;
use constant DBI_HAS_ASYNC => defined(&DBI::is_wouldblock) ? 1 : 0;
BEGIN {
    DBI->import(':async') if DBI_HAS_ASYNC;
}

sub _is_wouldblock {
    my ($val) = @_;
    return DBI_HAS_ASYNC && DBI::is_wouldblock($val);
}

sub _wouldblock_val {
    return DBI_HAS_ASYNC ? DBI::DBI_ASYNC_WOULDBLOCK() : undef;
}
use Scalar::Util qw(weaken);

our $VERSION  = '0.01';
our $err      = 0;
our $errstr   = '';
our $sqlstate = '';
our $drh;

sub driver {
    return $drh if $drh;
    my ($class, $attr) = @_;
    $class .= '::dr';
    $drh = DBI::_new_drh($class, {
        Name        => 'Spanner',
        Version     => $VERSION,
        Attribution => 'DBD::Spanner by C.J. Collier',
    });
    return $drh;
}

sub _parse_dsn {
    my ($dsn) = @_;
    my %params;
    return %params unless defined $dsn && length $dsn;

    if ($dsn !~ /=/) {
        $params{database} = $dsn;
        return %params;
    }

    for my $pair (split /;/, $dsn) {
        next unless length $pair;
        my ($k, $v) = split /=/, $pair, 2;
        next unless defined $k && length $k;
        $k = lc $k;
        $k = 'project'  if $k eq 'project_id';
        $k = 'instance' if $k eq 'instance_id';
        $k = 'database' if $k eq 'database_id';
        $params{$k} = defined $v ? $v : '';
    }

    if (defined $params{project} && defined $params{instance} && defined $params{database}
        && $params{database} !~ m{^projects/}) {
        $params{database} = 'projects/' . $params{project}
            . '/instances/' . $params{instance}
            . '/databases/' . $params{database};
    }

    return %params;
}

sub _extract_result_set {
    my ($response) = @_;
    my @fields;
    my @rows;

    return (\@fields, \@rows) unless defined $response;

    my $metadata = ref($response) eq 'HASH'
        ? $response->{metadata}
        : (eval { $response->can('metadata') } ? $response->metadata : undef);

    if (defined $metadata) {
        my $row_type = ref($metadata) eq 'HASH'
            ? $metadata->{row_type}
            : (eval { $metadata->can('row_type') } ? $metadata->row_type : undef);
        if (defined $row_type) {
            my $raw_fields = ref($row_type) eq 'HASH'
                ? $row_type->{fields}
                : (eval { $row_type->can('fields') } ? $row_type->fields : undef);
            if (ref($raw_fields) eq 'ARRAY') {
                for my $f (@{$raw_fields}) {
                    my $name = ref($f) eq 'HASH'
                        ? $f->{name}
                        : (eval { $f->can('name') } ? $f->name : $f);
                    push @fields, defined $name ? $name : '';
                }
            }
        }
    }

    my $raw_rows = ref($response) eq 'HASH'
        ? $response->{rows}
        : (eval { $response->can('rows') } ? $response->rows : undef);

    if (ref($raw_rows) eq 'ARRAY') {
        for my $r (@{$raw_rows}) {
            if (ref($r) eq 'ARRAY') {
                push @rows, [@{$r}];
            } elsif (ref($r) eq 'HASH' && ref($r->{values}) eq 'ARRAY') {
                push @rows, [@{ $r->{values} }];
            } elsif (eval { $r->can('values') }) {
                my $vals = $r->values || [];
                push @rows, [@{$vals}];
            }
        }
    }

    return (\@fields, \@rows);
}

sub _watcher_add {
    my ($dbh, $fd, $mode) = @_;
    return unless defined $fd;
    my $watcher = $dbh->{AsyncWatcher};
    if ($watcher && ref($watcher) eq 'HASH' && ref($watcher->{on_add}) eq 'CODE') {
        $watcher->{on_add}->($fd, $mode);
    }
}

sub _watcher_remove {
    my ($dbh, $fd) = @_;
    return unless defined $fd;
    my $watcher = $dbh->{AsyncWatcher};
    if ($watcher && ref($watcher) eq 'HASH' && ref($watcher->{on_remove}) eq 'CODE') {
        $watcher->{on_remove}->($fd);
    }
}

{
    package DBD::Spanner::dr;
    our @ISA = qw(DBD::_::dr);
    our $imp_data_size = 0;

    sub connect {
        my ($drh, $dsn, $user, $auth, $attr) = @_;
        $attr ||= {};

        my %dsn_params = DBD::Spanner::_parse_dsn($dsn);
        my $database = $attr->{spanner_database} // $dsn_params{database} // '';

        my $client = $attr->{spanner_client};
        if (!defined $client) {
            eval { require Google::Cloud::Spanner::V1::SpannerClient; 1 }
                or return $drh->set_err(1, 'Failed to load Google::Cloud::Spanner::V1::SpannerClient: ' . $@);

            my %client_args;
            $client_args{credentials} = $attr->{spanner_credentials} if defined $attr->{spanner_credentials};
            $client_args{transport}   = $attr->{spanner_transport}   if defined $attr->{spanner_transport};

            $client = eval { Google::Cloud::Spanner::V1::SpannerClient->new(%client_args) };
            return $drh->set_err(1, 'Failed to initialize SpannerClient: ' . $@)
                if !$client;
        }

        my $session = $attr->{spanner_session};
        if (!defined $session && length $database && eval { $client->can('create_session') }) {
            my $sess_resp = eval { $client->create_session(database => $database) };
            return $drh->set_err(1, 'Failed to create Spanner session: ' . $@)
                if $@;
            if (ref($sess_resp) eq 'HASH') {
                $session = $sess_resp->{name};
            } elsif (defined $sess_resp && eval { $sess_resp->can('name') }) {
                $session = $sess_resp->name();
            } else {
                $session = $sess_resp;
            }
        }

        my ($outer, $dbh) = DBI::_new_dbh($drh, {
            Name                => $dsn,
            spanner_database    => $database,
            spanner_session     => $session,
            spanner_client      => $client,
            spanner_pending     => [],
            spanner_watcher_fds => {},
        });

        $dbh->STORE('AutoCommit', 1);
        $dbh->STORE('Active', 1);

        # Spanner gRPC over HTTP/2 supports stream multiplexing by default.
        if (DBD::Spanner::DBI_HAS_ASYNC) {
            my $multiplex = exists $attr->{AsyncMultiplex} ? $attr->{AsyncMultiplex} : 1;
            $dbh->STORE('AsyncMultiplex', $multiplex ? 1 : 0);
        }

        return $outer;
    }

    sub data_sources {
        return ('dbi:Spanner:');
    }

    sub disconnect_all {
        return 1;
    }
}


1;
