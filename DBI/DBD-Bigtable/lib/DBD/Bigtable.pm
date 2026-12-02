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
    $watcher->{on_add}->($fd, $mode);
}

sub _watcher_remove {
    my ($dbh, $fd) = @_;
    my $watcher = $dbh->FETCH('AsyncWatcher');
    return unless ref($watcher) eq 'HASH' && ref($watcher->{on_remove}) eq 'CODE';
    $watcher->{on_remove}->($fd);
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
        $dbh->STORE('AsyncMultiplex', 1);
        $dbh->{bt_project}       = $params{project} if defined $params{project};
        $dbh->{bt_instance}      = $params{instance};
        $dbh->{bt_instance_name} = $instance_name;
        $dbh->{bt_app_profile}   = $params{app_profile} if defined $params{app_profile};
        $dbh->{bt_client}        = $attr->{bt_client}   if $attr && $attr->{bt_client};
        $dbh->{bt_pending_ops}   = [];
        $dbh->{bt_watched_fds}   = {};

        return $outer;

1;
