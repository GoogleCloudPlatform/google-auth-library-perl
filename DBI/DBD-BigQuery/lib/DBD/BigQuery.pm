package DBD::BigQuery;

use strict;
use warnings;
use DBI;
use Scalar::Util qw(weaken);
use File::Temp qw(tempfile);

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
        Name        => 'BigQuery',
        Version     => $VERSION,
        Attribution => 'DBD::BigQuery by C.J. Collier',
    });
    DBD::BigQuery::db->install_method('bq_create_read_session');
    DBD::BigQuery::st->install_method('bq_fetch_arrow_batch');
    DBD::BigQuery::st->install_method('bq_fetch_pdl');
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
        $k = 'project' if $k eq 'project_id';
        $k = 'dataset' if $k eq 'dataset_id';
        $params{$k} = defined $v ? $v : '';
    }
    return %params;
}

sub _extract_result_set {
    my ($response) = @_;
    my (@fields, @rows);
    return (\@fields, \@rows) unless defined $response && ref($response) eq 'HASH';

    if (ref($response->{schema}) eq 'HASH' && ref($response->{schema}{fields}) eq 'ARRAY') {
        for my $f (@{ $response->{schema}{fields} }) {
            push @fields, ref($f) eq 'HASH' ? ($f->{name} // '') : ($f // '');
        }
    }
    if (ref($response->{rows}) eq 'ARRAY') {
        for my $r (@{ $response->{rows} }) {
            next unless ref($r) eq 'HASH' && ref($r->{f}) eq 'ARRAY';
            push @rows, [ map { ref($_) eq 'HASH' ? $_->{v} : $_ } @{ $r->{f} } ];
        }
    }
    return (\@fields, \@rows);
}

sub _watcher_add {
    my ($dbh, $fd, $mode) = @_;
    my $watcher = $dbh->FETCH('AsyncWatcher');
    return unless ref($watcher) eq 'HASH' && ref($watcher->{on_add}) eq 'CODE';
    $watcher->{on_add}->($fd, $mode);
}

sub _watcher_remove {
    my ($dbh, $fd) = @_;
    my $watcher = $dbh->FETCH('AsyncWatcher');
    return unless ref($watcher) eq 'HASH' && ref($watcher->{on_remove}) eq 'CODE';
    $watcher->{on_remove}->($fd);
}

{
    package DBD::BigQuery::dr;

    our $imp_data_size = 0;

    sub connect {
        my ($drh, $dr_dsn, $user, $auth, $attr) = @_;
        my %params = DBD::BigQuery::_parse_dsn($dr_dsn);
        my $project = $params{project} || $ENV{GOOGLE_CLOUD_PROJECT} || $ENV{GCLOUD_PROJECT};
        unless (defined $project && length $project) {
            return $drh->set_err(1, 'BigQuery project is required in DSN or GOOGLE_CLOUD_PROJECT');
        }

        my ($outer, $dbh) = DBI::_new_dbh($drh, { Name => $dr_dsn });
        $dbh->STORE('Active', 1);
        $dbh->STORE('AsyncMultiplex', 1);
        $dbh->{bq_project}        = $project;
        $dbh->{bq_dataset}        = $params{dataset}  if defined $params{dataset};
        $dbh->{bq_location}       = $params{location} if defined $params{location};
        $dbh->{bq_client}         = $attr->{bq_client}         if $attr && $attr->{bq_client};
        $dbh->{bq_storage_client} = $attr->{bq_storage_client} if $attr && $attr->{bq_storage_client};
        $dbh->{bq_pending_ops}    = [];
        $dbh->{bq_watched_fds}    = {};

        $outer->install_method('bq_create_read_session', { O => 0x0004 }) if $outer->can('install_method');

        return $outer;
    }

    sub data_sources { return ('dbi:BigQuery:'); }
    sub disconnect_all { return 1; }
}

{
    package DBD::BigQuery::db;

    our $imp_data_size = 0;

    sub prepare {
        my ($dbh, $statement, $attribs) = @_;
        my ($outer, $sth) = DBI::_new_sth($dbh, { Statement => $statement });
        $sth->{bq_params}        = [];
        $sth->{bq_rows}          = [];
        $sth->{bq_row_idx}       = 0;
        $sth->{bq_arrow_batches} = [];
        $sth->{bq_arrow_schema}  = '';
        $sth->{bq_pending_op}    = undef;
        return $outer;
    }

    sub bq_create_read_session {
        my ($dbh, $table, $opts) = @_;
        $opts ||= {};
        my $client = $dbh->{bq_storage_client};
        unless ($client) {
            return $dbh->set_err(1, 'No bq_storage_client configured on dbh');
        }
        my $parent = 'projects/' . $dbh->{bq_project};
        my %args = (
            parent       => $parent,
            read_session => {
                table       => $table,
                data_format => $opts->{data_format} || 'ARROW',
            },
            (defined $opts->{max_stream_count} ? (max_stream_count => $opts->{max_stream_count}) : ()),
        );
        return $client->create_read_session(%args);
    }

    sub async_read_ready {
        my ($dbh) = @_;
        my $ops = $dbh->{bq_pending_ops} || [];
        my @remaining;
        my $progressed = 0;

        for my $entry (@{$ops}) {
            my $op  = $entry->{op};
            my $sth = $entry->{sth};
            my $res = $op->poll_read();
            if (defined $res) {
                $progressed = 1;
                if ($sth) {
                    my ($fields, $rows) = DBD::BigQuery::_extract_result_set($res);
                    $sth->{bq_rows}       = $rows;
                    $sth->{bq_row_idx}    = 0;
                    $sth->{bq_pending_op} = undef;
                    $sth->STORE('NUM_OF_FIELDS', scalar(@{$fields})) if @{$fields};
                    $sth->{NAME} = $fields if @{$fields};
                    $sth->STORE('AsyncWantRead', 0) if DBD::BigQuery::DBI_HAS_ASYNC;
                }
            }
            if (!$op->is_done()) {
                push @remaining, $entry;
            }
        }

        $dbh->{bq_pending_ops} = \@remaining;
        if (!@remaining) {
            $dbh->STORE('AsyncWantRead', 0) if DBD::BigQuery::DBI_HAS_ASYNC;
            my $watched = $dbh->{bq_watched_fds} || {};
            for my $fd (keys %{$watched}) {
                DBD::BigQuery::_watcher_remove($dbh, $fd);
                delete $watched->{$fd};
            }
        }
        return $progressed ? 1 : 0;
    }

    sub async_write_ready {
        my ($dbh) = @_;
        $dbh->STORE('AsyncWantWrite', 0) if DBD::BigQuery::DBI_HAS_ASYNC;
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
            $dbh->{bq_autocommit} = $val ? 1 : 0;
            return 1;
        }
        if ($attr =~ /^bq_/) {
            $dbh->{$attr} = $val;
            return 1;
        }
        return $dbh->SUPER::STORE($attr, $val);
    }

    sub FETCH {
        my ($dbh, $attr) = @_;
        return $dbh->{bq_autocommit} // 1 if $attr eq 'AutoCommit';
        return $dbh->{$attr} if $attr =~ /^bq_/;
        return $dbh->SUPER::FETCH($attr);
    }
}

{
    package DBD::BigQuery::st;

    our $imp_data_size = 0;


1;
