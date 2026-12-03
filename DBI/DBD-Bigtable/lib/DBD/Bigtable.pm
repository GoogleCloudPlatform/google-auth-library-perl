package DBD::Bigtable;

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
        Name        => 'Bigtable',
        Version     => $VERSION,
        Attribution => 'DBD::Bigtable by C.J. Collier',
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
        $k = 'project'     if $k eq 'project_id';
        $k = 'instance'    if $k eq 'instance_id';
        $k = 'app_profile' if $k eq 'app_profile_id';
        $params{$k} = defined $v ? $v : '';
    }
    if (defined $params{project} && defined $params{instance}
        && $params{instance} !~ m{^projects/}) {
        $params{instance_name} = 'projects/' . $params{project} . '/instances/' . $params{instance};
    } elsif (defined $params{instance} && $params{instance} =~ m{^projects/}) {
        $params{instance_name} = $params{instance};
    }
    return %params;
}

sub _extract_result_set {
    my ($response) = @_;
    my (@fields, @rows);
    return (\@fields, \@rows) unless defined $response && ref($response) eq 'HASH';

    if (ref($response->{metadata}) eq 'HASH'
        && ref($response->{metadata}{proto_schema}) eq 'HASH'
        && ref($response->{metadata}{proto_schema}{columns}) eq 'ARRAY') {
        for my $col (@{ $response->{metadata}{proto_schema}{columns} }) {
            push @fields, ref($col) eq 'HASH' ? ($col->{name} // '') : ($col // '');
        }
    }
    if (ref($response->{rows}) eq 'ARRAY') {
        for my $r (@{ $response->{rows} }) {
            if (ref($r) eq 'ARRAY') {
                push @rows, $r;
            } elsif (ref($r) eq 'HASH' && ref($r->{values}) eq 'ARRAY') {
                push @rows, $r->{values};
            }
        }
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
    package DBD::Bigtable::dr;

    our $imp_data_size = 0;

    sub connect {
        my ($drh, $dr_dsn, $user, $auth, $attr) = @_;
        my %params = DBD::Bigtable::_parse_dsn($dr_dsn);
        my $instance_name = $params{instance_name};
        unless (defined $instance_name && length $instance_name) {
            return $drh->set_err(1, 'Bigtable project and instance are required in DSN');
        }

        my ($outer, $dbh) = DBI::_new_dbh($drh, { Name => $dr_dsn });
        $dbh->STORE('Active', 1);
        $dbh->STORE('AsyncMultiplex', 1) if DBD::Bigtable::DBI_HAS_ASYNC;
        $dbh->{bt_project}       = $params{project} if defined $params{project};
        $dbh->{bt_instance}      = $params{instance};
        $dbh->{bt_instance_name} = $instance_name;
        $dbh->{bt_app_profile}   = $params{app_profile} if defined $params{app_profile};
        $dbh->{bt_client}        = $attr->{bt_client}   if $attr && $attr->{bt_client};
        $dbh->{bt_pending_ops}   = [];
        $dbh->{bt_watched_fds}   = {};

        return $outer;
    }

    sub data_sources   { return ('dbi:Bigtable:'); }
    sub disconnect_all { return 1; }
}

{
    package DBD::Bigtable::db;

    our $imp_data_size = 0;

    sub prepare {
        my ($dbh, $statement, $attribs) = @_;
        my ($outer, $sth) = DBI::_new_sth($dbh, { Statement => $statement });
        $sth->{bt_params}     = [];
        $sth->{bt_rows}       = [];
        $sth->{bt_row_idx}    = 0;
        $sth->{bt_pending_op} = undef;
        return $outer;
    }

    sub _async_read_ready {
        my ($dbh) = @_;
        my $ops = $dbh->{bt_pending_ops} || [];
        my @remaining;
        my $progressed = 0;

        for my $entry (@{$ops}) {
            my $op  = $entry->{op};
            my $sth = $entry->{sth};
            my $res = $op->poll_read();
            if (defined $res) {
                $progressed = 1;
                if ($sth) {
                    my ($fields, $rows) = DBD::Bigtable::_extract_result_set($res);
                    $sth->{bt_rows}       = $rows;
                    $sth->{bt_row_idx}    = 0;
                    $sth->{bt_pending_op} = undef;
                    $sth->STORE('NUM_OF_FIELDS', scalar(@{$fields})) if @{$fields};
                    $sth->{NAME} = $fields if @{$fields};
                    $sth->STORE('AsyncWantRead', 0) if DBD::Bigtable::DBI_HAS_ASYNC;
                }
            }
            push @remaining, $entry unless $op->is_done();
        }

        $dbh->{bt_pending_ops} = \@remaining;
        if (!@remaining) {
            $dbh->STORE('AsyncWantRead', 0) if DBD::Bigtable::DBI_HAS_ASYNC;
            my $watched = $dbh->{bt_watched_fds} || {};
            for my $fd (keys %{$watched}) {
                DBD::Bigtable::_watcher_remove($dbh, $fd);
                delete $watched->{$fd};
            }
        }
        return $progressed ? 1 : 0;
    }

    sub _async_write_ready {
        my ($dbh) = @_;
        $dbh->STORE('AsyncWantWrite', 0) if DBD::Bigtable::DBI_HAS_ASYNC;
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
            $dbh->{bt_autocommit} = $val ? 1 : 0;
            return 1;
        }
        if ($attr =~ /^bt_/) {
            $dbh->{$attr} = $val;
            return 1;
        }
        return $dbh->SUPER::STORE($attr, $val);
    }

    sub FETCH {
        my ($dbh, $attr) = @_;
        return $dbh->{bt_autocommit} // 1 if $attr eq 'AutoCommit';
        return $dbh->{$attr} if $attr =~ /^bt_/;
        return $dbh->SUPER::FETCH($attr);
    }
}

{
    package DBD::Bigtable::st;

    our $imp_data_size = 0;

    sub bind_param {
        my ($sth, $p_num, $val, $attr) = @_;
        $sth->{bt_params}->[$p_num - 1] = $val;
        return 1;
    }

    sub execute {
        my ($sth, @bind_values) = @_;
        my $dbh    = $sth->{Database};
        my $client = $dbh->{bt_client};
        unless ($client) {
            return $sth->set_err(1, 'No bt_client configured on dbh');
        }

        my @params = @bind_values ? @bind_values : @{ $sth->{bt_params} || [] };
        my %req = (
            instance_name => $dbh->{bt_instance_name},
            query         => $sth->{Statement},
            (defined $dbh->{bt_app_profile} ? (app_profile_id => $dbh->{bt_app_profile}) : ()),
            (@params ? (params => { map { ('p' . ($_ + 1)) => $params[$_] } 0 .. $#params }) : ()),
        );

        if (DBD::Bigtable::DBI_HAS_ASYNC && $dbh->FETCH('Async')) {
            my $op = $client->execute_query_async(%req);
            $sth->{bt_pending_op} = $op;
            $sth->STORE('AsyncWantRead', 1);
            $dbh->STORE('AsyncWantRead', 1);

            my $entry = { op => $op, sth => $sth };
            Scalar::Util::weaken($entry->{sth});
            push @{ $dbh->{bt_pending_ops} }, $entry;

            my $fd = $op->fileno();
            if (defined $fd && !$dbh->{bt_watched_fds}{$fd}) {
                $dbh->{bt_watched_fds}{$fd} = 1;
                DBD::Bigtable::_watcher_add($dbh, $fd, 'r');
            }

            $sth->set_err(DBD::Bigtable::_wouldblock_val(), 'Async query in progress', 'HYAS0');
            return '0E0';
        }

        my $res = $client->execute_query(%req);
        my ($fields, $rows) = DBD::Bigtable::_extract_result_set($res);
        $sth->{bt_rows}    = $rows;
        $sth->{bt_row_idx} = 0;
        $sth->STORE('NUM_OF_FIELDS', scalar(@{$fields})) if @{$fields};
        $sth->{NAME} = $fields if @{$fields};
        $sth->STORE('Active', 1);
        return scalar(@{$rows}) || '0E0';
    }

    sub fetchrow_arrayref {
        my ($sth) = @_;
        my $rows = $sth->{bt_rows} || [];
        my $idx  = $sth->{bt_row_idx} || 0;
        if ($idx >= scalar(@{$rows})) {
            $sth->STORE('Active', 0);
            return undef;
        }
        $sth->{bt_row_idx} = $idx + 1;
        return $sth->_set_fbav($rows->[$idx]);
    }
    *fetch = \&fetchrow_arrayref;

    sub fetch_async_row {
        my ($sth) = @_;
        if ($sth->{bt_pending_op} && !$sth->{bt_pending_op}->is_done()) {
            return DBD::Bigtable::_wouldblock_val();
        }
        return $sth->fetchrow_arrayref();
    }

    sub fetch_async_hashref {
        my ($sth) = @_;
        if ($sth->{bt_pending_op} && !$sth->{bt_pending_op}->is_done()) {
            return DBD::Bigtable::_wouldblock_val();
        }
        return $sth->fetchrow_hashref();
    }

    sub finish {
        my ($sth) = @_;
        $sth->{bt_rows}    = [];
        $sth->{bt_row_idx} = 0;
        $sth->STORE('Active', 0);
        return 1;
    }

    sub rows {
        my ($sth) = @_;
        return scalar(@{ $sth->{bt_rows} || [] });
    }

    sub STORE {
        my ($sth, $attr, $val) = @_;
        if ($attr =~ /^bt_/) {
            $sth->{$attr} = $val;
            return 1;
        }
        return $sth->SUPER::STORE($attr, $val);
    }

    sub FETCH {
        my ($sth, $attr) = @_;
        return $sth->{$attr} if $attr =~ /^bt_/ || $attr eq 'NAME';
        return $sth->SUPER::FETCH($attr);
    }
}

1;

__END__

=head1 NAME

DBD::Bigtable - DBI driver for Google Cloud Bigtable (GoogleSQL v2)

=head1 SYNOPSIS

    use DBI;

    my $dbh = DBI->connect(
        'dbi:Bigtable:project=my-project;instance=my-instance;app_profile=default',
        '', '', { RaiseError => 1 }
    );

=head1 DESCRIPTION

C<DBD::Bigtable> provides a L<DBI> interface to Google Cloud Bigtable's v2
GoogleSQL C<ExecuteQuery> API with synchronous and non-blocking C<DBI :async>
HTTP/2 multiplexing support.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 LICENSE

Apache License 2.0.

=cut
