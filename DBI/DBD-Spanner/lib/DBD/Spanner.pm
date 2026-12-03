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
        if (defined(&DBI::_notify_async_watcher)) { DBI::_notify_async_watcher($dbh, $fd, 'on_add', $mode); } else { $watcher->{on_add}->($fd, $mode); }
    }
}

sub _watcher_remove {
    my ($dbh, $fd) = @_;
    return unless defined $fd;
    my $watcher = $dbh->{AsyncWatcher};
    if ($watcher && ref($watcher) eq 'HASH' && ref($watcher->{on_remove}) eq 'CODE') {
        if (defined(&DBI::_notify_async_watcher)) { DBI::_notify_async_watcher($dbh, $fd, 'on_remove'); } else { $watcher->{on_remove}->($fd); }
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

{
    package DBD::Spanner::db;
    our @ISA = qw(DBD::_::db);
    our $imp_data_size = 0;

    sub STORE {
        my ($dbh, $attr, $val) = @_;
        if ($attr eq 'AutoCommit') {
            $val = $val ? -901 : -900;
        } elsif ($attr =~ /^spanner_/) {
            my $inner = tied(%{$dbh}) || $dbh;
            $inner->{$attr} = $val;
            return 1;
        }
        return $dbh->SUPER::STORE($attr, $val);
    }

    sub FETCH {
        my ($dbh, $attr) = @_;
        if ($attr =~ /^spanner_/) {
            my $inner = tied(%{$dbh}) || $dbh;
            return $inner->{$attr};
        }
        return $dbh->SUPER::FETCH($attr);
    }

    sub prepare {
        my ($dbh, $statement, $attr) = @_;
        $attr ||= {};

        my ($outer, $sth) = DBI::_new_sth($dbh, {
            Statement          => $statement,
            spanner_rows       => [],
            spanner_async_op   => undef,
            spanner_done       => 0,
            spanner_schema_set => 0,
        });

        $sth->STORE('Active', 0);
        return $outer;
    }

    sub ping {
        my ($dbh) = @_;
        return $dbh->FETCH('Active') ? 1 : 0;
    }

    sub commit {
        my ($dbh) = @_;
        return 1;
    }

    sub rollback {
        my ($dbh) = @_;
        return 1;
    }

    sub disconnect {
        my ($dbh) = @_;
        my $inner = tied(%{$dbh}) || $dbh;
        $inner->{spanner_pending} = [];
        $dbh->STORE('AsyncWantRead', 0);
        $dbh->STORE('AsyncWantWrite', 0);
        $dbh->STORE('Active', 0);
        return 1;
    }

    sub _async_read_ready {
        my ($dbh) = @_;
        my $inner   = tied(%{$dbh}) || $dbh;
        my $pending = $inner->{spanner_pending} || [];
        return 0 unless @{$pending};

        my $progress = 0;
        my @still_pending;

        for my $entry (@{$pending}) {
            my $sth = $entry->{sth};
            my $op  = $entry->{op};
            next unless defined $sth && defined $op;

            my $inner_sth = tied(%{$sth}) || $sth;
            my $res;

            if (ref($op) && eval { $op->can('poll_read') }) {
                $res = $op->poll_read();
            } elsif (ref($op) eq 'HASH' && ref($op->{poll_read}) eq 'CODE') {
                $res = $op->{poll_read}->();
            }

            if (defined $res) {
                $progress = 1;
                my ($fields, $rows) = DBD::Spanner::_extract_result_set($res);
                if (@{$fields} && !$inner_sth->{spanner_schema_set}) {
                    $sth->STORE('NUM_OF_FIELDS', scalar @{$fields});
                    $inner_sth->{NAME} = $fields;
                    $inner_sth->{spanner_schema_set} = 1;
                }
                if (@{$rows}) {
                    push @{ $inner_sth->{spanner_rows} }, @{$rows};
                }

                my $is_complete = 1;
                if (ref($op) && eval { $op->can('is_done') }) {
                    $is_complete = $op->is_done() ? 1 : 0;
                }

                if ($is_complete) {
                    $inner_sth->{spanner_done}     = 1;
                    $inner_sth->{spanner_async_op} = undef;
                    $sth->STORE('AsyncWantRead', 0) if DBD::Spanner::DBI_HAS_ASYNC;
                } else {
                    push @still_pending, $entry;
                }
            } else {
                push @still_pending, $entry;
            }
        }

        $inner->{spanner_pending} = \@still_pending;

        if (!@still_pending) {
            $dbh->STORE('AsyncWantRead', 0);
            my $fds = $inner->{spanner_watcher_fds} || {};
            for my $fd (keys %{$fds}) {
                DBD::Spanner::_watcher_remove($dbh, $fd);
                delete $fds->{$fd};
            }
        }

        return $progress;
    }

    sub _async_write_ready {
        my ($dbh) = @_;
        my $inner   = tied(%{$dbh}) || $dbh;
        my $pending = $inner->{spanner_pending} || [];
        my $progress = 0;

        for my $entry (@{$pending}) {
            my $op = $entry->{op};
            if (ref($op) && eval { $op->can('poll_write') }) {
                $progress = 1 if $op->poll_write();
            }
        }

        $dbh->STORE('AsyncWantWrite', 0);
        return $progress || 1;
    }
}

{
    package DBD::Spanner::st;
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
    our @ISA = qw(DBD::_::st);
    our $imp_data_size = 0;

    sub _build_request {
        my ($sth, $inner_dbh, @bind_values) = @_;
        my %req = (
            session => $inner_dbh->{spanner_session},
            sql     => $sth->{Statement},
        );
        if (@bind_values) {
            my %params;
            for my $i (0 .. $#bind_values) {
                $params{ 'p' . ($i + 1) } = $bind_values[$i];
            }
            $req{params} = \%params;
        }
        return \%req;
    }

    sub execute {
        my ($sth, @bind_values) = @_;
        my $dbh       = $sth->{Database};
        my $inner_dbh = tied(%{$dbh}) || $dbh;
        my $inner_sth = tied(%{$sth}) || $sth;
        my $client    = $inner_dbh->{spanner_client};

        $inner_sth->{spanner_rows}       = [];
        $inner_sth->{spanner_done}       = 0;
        $inner_sth->{spanner_schema_set} = 0;
        $inner_sth->{spanner_async_op}   = undef;

        my $req      = _build_request($sth, $inner_dbh, @bind_values);
        my $is_async = DBD::Spanner::DBI_HAS_ASYNC && ($sth->FETCH('Async') || $dbh->FETCH('Async'));

        if ($is_async) {
            my $op;
            if (eval { $client->can('execute_streaming_sql_async') }) {
                $op = $client->execute_streaming_sql_async(%{$req});
            } elsif (eval { $client->can('transport') } && $client->transport && eval { $client->transport->can('call_async') }) {
                $op = $client->transport->call_async({
                    service        => 'google.spanner.v1.Spanner',
                    method         => 'ExecuteStreamingSql',
                    request        => $req,
                    response_class => 'Google::Spanner::V1::ResultSet::PartialResultSet',
                });
            } else {
                return $sth->set_err(1, 'Spanner client/transport does not support non-blocking async execution');
            }

            $inner_sth->{spanner_async_op} = $op;
            $sth->STORE('Active', 1);
            $sth->STORE('AsyncWantRead', 1);
            $dbh->STORE('AsyncWantRead', 1);

            my $entry = { sth => $sth, op => $op };
            weaken($entry->{sth});
            push @{ $inner_dbh->{spanner_pending} }, $entry;

            my $fd;
            if (ref($op) && eval { $op->can('fileno') }) {
                $fd = $op->fileno();
            } elsif (ref($op) eq 'HASH' && defined $op->{fd}) {
                $fd = $op->{fd};
            }
            if (defined $fd && !$inner_dbh->{spanner_watcher_fds}->{$fd}) {
                $inner_dbh->{spanner_watcher_fds}->{$fd} = 1;
                DBD::Spanner::_watcher_add($dbh, $fd, 'r');
            }

            $sth->set_err(DBD::Spanner::_wouldblock_val(), 'Asynchronous Would Block', 'HYAS0');
            return '0E0';
        }

        my $response = eval {
            if (eval { $client->can('execute_sql') }) {
                return $client->execute_sql(%{$req});
            }
            return $client->transport->call({
                service        => 'google.spanner.v1.Spanner',
                method         => 'ExecuteSql',
                request        => $req,
                response_class => 'Google::Spanner::V1::ResultSet::ResultSet',
            });
        };
        if ($@) {
            return $sth->set_err(1, 'Spanner ExecuteSql failed: ' . $@);
        }

        my ($fields, $rows) = DBD::Spanner::_extract_result_set($response);
        if (@{$fields}) {
            $sth->STORE('NUM_OF_FIELDS', scalar @{$fields});
            $inner_sth->{NAME} = $fields;
            $inner_sth->{spanner_schema_set} = 1;
        }
        $inner_sth->{spanner_rows} = $rows;
        $inner_sth->{spanner_done} = 1;
        $sth->STORE('Active', 1);

        my $count = scalar @{$rows};
        return $count == 0 ? '0E0' : $count;
    }

    sub _async_read_ready {
        my ($sth) = @_;
        my $dbh = $sth->{Database};
        return $dbh->_async_read_ready();
    }

    sub _async_write_ready {
        my ($sth) = @_;
        my $dbh = $sth->{Database};
        return $dbh->_async_write_ready();
    }

    sub fetch_async_row {
        my ($sth) = @_;
        my $inner_sth = tied(%{$sth}) || $sth;

        if (@{ $inner_sth->{spanner_rows} }) {
            return shift @{ $inner_sth->{spanner_rows} };
        }

        if (DBD::Spanner::DBI_HAS_ASYNC && ($sth->FETCH('AsyncWantRead') || ($inner_sth->{spanner_async_op} && !$inner_sth->{spanner_done}))) {
            $sth->set_err(DBD::Spanner::_wouldblock_val(), 'Asynchronous Would Block', 'HYAS0');
            return DBD::Spanner::_wouldblock_val();
        }

        $sth->STORE('Active', 0);
        return undef;
    }

    sub fetchrow_arrayref {
        my ($sth) = @_;
        my $row = $sth->fetch_async_row();
        return undef if !defined $row || DBD::Spanner::_is_wouldblock($row);
        return $sth->_set_fbav($row);
    }
    *fetch = \&fetchrow_arrayref;

    sub finish {
        my ($sth) = @_;
        my $inner_sth = tied(%{$sth}) || $sth;
        $inner_sth->{spanner_rows}     = [];
        $inner_sth->{spanner_async_op} = undef;
        $inner_sth->{spanner_done}     = 1;
        $sth->STORE('AsyncWantRead', 0) if DBD::Spanner::DBI_HAS_ASYNC;
        $sth->STORE('Active', 0);
        return 1;
    }
}

1;

__END__

=head1 NAME

DBD::Spanner - DBI driver for Google Cloud Spanner with non-blocking async support

=head1 SYNOPSIS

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

    my $dbh = DBI->connect(
        'dbi:Spanner:project=my-project;instance=my-inst;database=my-db',
        '', '',
        { RaiseError => 1, Async => 1 }
    );

    my $sth = $dbh->prepare('SELECT id, name FROM users');
    my $rv  = $sth->execute(); # returns '0E0' with DBI_ASYNC_WOULDBLOCK / HYAS0

    # When event loop signals readiness:
    $dbh->_async_read_ready();

    while (my $row = $sth->fetch_async_row()) {
        ...
    }

=head1 DESCRIPTION

C<DBD::Spanner> is a DBI driver for Google Cloud Spanner built on
L<Google::Cloud::Spanner::V1::SpannerClient>. It supports both
synchronous execution and the DBI 1.656+ non-blocking asynchronous execution
protocol (C<Async>, C<AsyncMultiplex>, C<AsyncWatcher>, C<_async_read_ready>,
C<_async_write_ready>, C<fetch_async_row>, and C<fetch_async_hashref>).

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 C.J. Collier.

Released under the Apache 2.0 license.

=cut
