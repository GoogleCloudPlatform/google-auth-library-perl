package DBD::Datastore;

use strict;
use warnings;
use DBI;
use Scalar::Util qw(weaken);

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
        Name        => 'Datastore',
        Version     => $VERSION,
        Attribution => 'DBD::Datastore by C.J. Collier',
    });
    return $drh;
}

sub _parse_dsn {
    my ($dsn) = @_;
    my %params;
    return %params unless defined $dsn && length $dsn;
    for my $pair (split /;/, $dsn) {
        next unless length $pair;
        my ($k, $v) = split /=/, $pair, 2;
        next unless defined $k && length $k;
        $k = lc $k;
        $k = 'project'   if $k eq 'project_id';
        $k = 'database'  if $k eq 'database_id';
        $k = 'namespace' if $k eq 'namespace_id';
        $params{$k} = defined $v ? $v : '';
    }
    return %params;
}

sub _unwrap_ds_value {
    my ($val) = @_;
    return $val unless ref($val) eq 'HASH';
    for my $k (qw(string_value integer_value double_value boolean_value timestamp_value blob_value)) {
        return $val->{$k} if exists $val->{$k};
    }
    return undef if exists $val->{null_value};
    return $val;
}

sub _extract_result_set {
    my ($response) = @_;
    my (@fields, @rows);
    return (\@fields, \@rows) unless defined $response && ref($response) eq 'HASH';

    my $batch = $response->{batch};
    return (\@fields, \@rows) unless ref($batch) eq 'HASH' && ref($batch->{entity_results}) eq 'ARRAY';

    my %seen;
    for my $er (@{ $batch->{entity_results} }) {
        my $props = ref($er) eq 'HASH' && ref($er->{entity}) eq 'HASH' ? $er->{entity}{properties} : undef;
        next unless ref($props) eq 'HASH';
        for my $k (sort keys %{$props}) {
            next if $seen{$k}++;
            push @fields, $k;
        }
    }

    for my $er (@{ $batch->{entity_results} }) {
        my $props = ref($er) eq 'HASH' && ref($er->{entity}) eq 'HASH' ? $er->{entity}{properties} : {};
        push @rows, [ map { _unwrap_ds_value($props->{$_}) } @fields ];
    }
    return (\@fields, \@rows);
}

sub _watcher_add {
    my ($dbh, $fd, $mode) = @_;
    my $watcher = $dbh->FETCH('AsyncWatcher');
    return unless ref($watcher) eq 'HASH' && ref($watcher->{on_add}) eq 'CODE';
    if (defined(&DBI::_notify_async_watcher)) { DBI::_notify_async_watcher($dbh, $fd, 'on_add', $mode); } else { $watcher->{on_add}->($fd, $mode); }
}

sub _watcher_remove {
    my ($dbh, $fd) = @_;
    my $watcher = $dbh->FETCH('AsyncWatcher');
    return unless ref($watcher) eq 'HASH' && ref($watcher->{on_remove}) eq 'CODE';
    if (defined(&DBI::_notify_async_watcher)) { DBI::_notify_async_watcher($dbh, $fd, 'on_remove'); } else { $watcher->{on_remove}->($fd); }
}

{
    package DBD::Datastore::dr;

    our $imp_data_size = 0;

    sub connect {
        my ($drh, $dr_dsn, $user, $auth, $attr) = @_;
        my %params  = DBD::Datastore::_parse_dsn($dr_dsn);
        my $project = $params{project} || $ENV{GOOGLE_CLOUD_PROJECT} || $ENV{GCLOUD_PROJECT};
        unless (defined $project && length $project) {
            return $drh->set_err(1, 'Datastore project is required in DSN or GOOGLE_CLOUD_PROJECT');
        }

        my ($outer, $dbh) = DBI::_new_dbh($drh, { Name => $dr_dsn });
        $dbh->STORE('Active', 1);
        $dbh->STORE('AsyncMultiplex', 1) if DBD::Datastore::DBI_HAS_ASYNC;
        $dbh->{ds_project}     = $project;
        $dbh->{ds_database}    = $params{database}  if defined $params{database};
        $dbh->{ds_namespace}   = $params{namespace} if defined $params{namespace};
        $dbh->{ds_client}      = $attr->{ds_client} if $attr && $attr->{ds_client};
        $dbh->{ds_pending_ops} = [];
        $dbh->{ds_watched_fds} = {};

        return $outer;
    }

    sub data_sources   { return ('dbi:Datastore:'); }
    sub disconnect_all { return 1; }
}

{
    package DBD::Datastore::db;

    our $imp_data_size = 0;

    sub prepare {
        my ($dbh, $statement, $attribs) = @_;
        my ($outer, $sth) = DBI::_new_sth($dbh, { Statement => $statement });
        $sth->{ds_params}     = [];
        $sth->{ds_rows}       = [];
        $sth->{ds_row_idx}    = 0;
        $sth->{ds_pending_op} = undef;
        return $outer;
    }

    sub _async_read_ready {
        my ($dbh) = @_;
        my $ops = $dbh->{ds_pending_ops} || [];
        my @remaining;
        my $progressed = 0;

        for my $entry (@{$ops}) {
            my $op  = $entry->{op};
            my $sth = $entry->{sth};
            my $res = $op->poll_read();
            if (defined $res) {
                $progressed = 1;
                if ($sth) {
                    my ($fields, $rows) = DBD::Datastore::_extract_result_set($res);
                    $sth->{ds_rows}       = $rows;
                    $sth->{ds_row_idx}    = 0;
                    $sth->{ds_pending_op} = undef;
                    $sth->STORE('NUM_OF_FIELDS', scalar(@{$fields})) if @{$fields};
                    $sth->{NAME} = $fields if @{$fields};
                    $sth->STORE('AsyncWantRead', 0) if DBD::Datastore::DBI_HAS_ASYNC;
                }
            }
            push @remaining, $entry unless $op->is_done();
        }

        $dbh->{ds_pending_ops} = \@remaining;
        if (!@remaining) {
            $dbh->STORE('AsyncWantRead', 0) if DBD::Datastore::DBI_HAS_ASYNC;
            my $watched = $dbh->{ds_watched_fds} || {};
            for my $fd (keys %{$watched}) {
                DBD::Datastore::_watcher_remove($dbh, $fd);
                delete $watched->{$fd};
            }
        }
        return $progressed ? 1 : 0;
    }

    sub _async_write_ready {
        my ($dbh) = @_;
        $dbh->STORE('AsyncWantWrite', 0) if DBD::Datastore::DBI_HAS_ASYNC;
        return 1;
    }

    sub ping {
        my ($dbh) = @_;
        return $dbh->FETCH('Active') ? 1 : 0;
    }

    sub disconnect {
        my ($dbh) = @_;
        $dbh->STORE('Active', 0);
        return 1;
    }

    sub STORE {
        my ($dbh, $attr, $val) = @_;
        if ($attr eq 'AutoCommit') {
            $dbh->{ds_autocommit} = $val ? 1 : 0;
            return 1;
        }
        if ($attr =~ /^ds_/) {
            $dbh->{$attr} = $val;
            return 1;
        }
        return $dbh->SUPER::STORE($attr, $val);
    }

    sub FETCH {
        my ($dbh, $attr) = @_;
        return $dbh->{ds_autocommit} // 1 if $attr eq 'AutoCommit';
        return $dbh->{$attr} if $attr =~ /^ds_/;
        return $dbh->SUPER::FETCH($attr);
    }
}

{
    package DBD::Datastore::st;

    our $imp_data_size = 0;

    sub bind_param {
        my ($sth, $p_num, $val, $attr) = @_;
        $sth->{ds_params}->[$p_num - 1] = $val;
        return 1;
    }

    sub execute {
        my ($sth, @bind_values) = @_;
        my $dbh    = $sth->{Database};
        my $client = $dbh->{ds_client};
        unless ($client) {
            return $sth->set_err(1, 'No ds_client configured on dbh');
        }

        my @params = @bind_values ? @bind_values : @{ $sth->{ds_params} || [] };
        my %gql = (
            query_string => $sth->{Statement},
            (@params ? (positional_bindings => [ map { { value => $_ } } @params ]) : ()),
        );
        my %req = (
            project_id => $dbh->{ds_project},
            gql_query  => \%gql,
            (defined $dbh->{ds_database} ? (database_id => $dbh->{ds_database}) : ()),
            (defined $dbh->{ds_namespace} ? (partition_id => { namespace_id => $dbh->{ds_namespace} }) : ()),
        );

        if (DBD::Datastore::DBI_HAS_ASYNC && $dbh->FETCH('Async')) {
            my $op = $client->run_query_async(%req);
            $sth->{ds_pending_op} = $op;
            $sth->STORE('AsyncWantRead', 1);
            $dbh->STORE('AsyncWantRead', 1);

            my $entry = { op => $op, sth => $sth };
            Scalar::Util::weaken($entry->{sth});
            push @{ $dbh->{ds_pending_ops} }, $entry;

            my $fd = $op->fileno();
            if (defined $fd && !$dbh->{ds_watched_fds}{$fd}) {
                $dbh->{ds_watched_fds}{$fd} = 1;
                DBD::Datastore::_watcher_add($dbh, $fd, 'r');
            }

            $sth->set_err(DBD::Datastore::_wouldblock_val(), 'Async GQL query in progress', 'HYAS0');
            return '0E0';
        }

        my $res = $client->run_query(%req);
        my ($fields, $rows) = DBD::Datastore::_extract_result_set($res);
        $sth->{ds_rows}    = $rows;
        $sth->{ds_row_idx} = 0;
        $sth->STORE('NUM_OF_FIELDS', scalar(@{$fields})) if @{$fields};
        $sth->{NAME} = $fields if @{$fields};
        $sth->STORE('Active', 1);
        return scalar(@{$rows}) || '0E0';
    }

    sub fetchrow_arrayref {
        my ($sth) = @_;
        my $rows = $sth->{ds_rows} || [];
        my $idx  = $sth->{ds_row_idx} || 0;
        if ($idx >= scalar(@{$rows})) {
            $sth->STORE('Active', 0);
            return undef;
        }
        $sth->{ds_row_idx} = $idx + 1;
        return $sth->_set_fbav($rows->[$idx]);
    }
    *fetch = \&fetchrow_arrayref;

    sub fetch_async_row {
        my ($sth) = @_;
        if ($sth->{ds_pending_op} && !$sth->{ds_pending_op}->is_done()) {
            return DBD::Datastore::_wouldblock_val();
        }
        return $sth->fetchrow_arrayref();
    }

    sub fetch_async_hashref {
        my ($sth) = @_;
        if ($sth->{ds_pending_op} && !$sth->{ds_pending_op}->is_done()) {
            return DBD::Datastore::_wouldblock_val();
        }
        return $sth->fetchrow_hashref();
    }

    sub finish {
        my ($sth) = @_;
        $sth->{ds_rows}    = [];
        $sth->{ds_row_idx} = 0;
        $sth->STORE('Active', 0);
        return 1;
    }

    sub rows {
        my ($sth) = @_;
        return scalar(@{ $sth->{ds_rows} || [] });
    }

    sub STORE {
        my ($sth, $attr, $val) = @_;
        if ($attr =~ /^ds_/) {
            $sth->{$attr} = $val;
            return 1;
        }
        return $sth->SUPER::STORE($attr, $val);
    }

    sub FETCH {
        my ($sth, $attr) = @_;
        return $sth->{$attr} if $attr =~ /^ds_/ || $attr eq 'NAME';
        return $sth->SUPER::FETCH($attr);
    }
}

1;

__END__

=head1 NAME

DBD::Datastore - DBI driver for Google Cloud Datastore (GQL v1)

=head1 SYNOPSIS

    use DBI;

    my $dbh = DBI->connect(
        'dbi:Datastore:project=my-project;namespace=prod',
        '', '', { RaiseError => 1 }
    );

=head1 DESCRIPTION

C<DBD::Datastore> provides a L<DBI> interface to Google Cloud Datastore's v1
GQL C<RunQuery> API with synchronous and non-blocking C<DBI :async> HTTP/2
multiplexing support.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 LICENSE

Apache License 2.0.

=cut
