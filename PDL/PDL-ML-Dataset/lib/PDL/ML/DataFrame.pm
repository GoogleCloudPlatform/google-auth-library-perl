package PDL::ML::DataFrame;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP qw(decode_json);
use Scalar::Util qw(blessed looks_like_number);
use PDL::LiteF;

our $VERSION = '0.001';

sub _col_len {
    my ($v) = @_;
    return $v->dim(0) if blessed($v) && $v->isa('PDL');
    return scalar(@$v) if ref($v) eq 'ARRAY';
    croak 'Column values must be a 1-D PDL ndarray or arrayref';
}

sub new {
    my ($class, %args) = @_;
    my $cols = $args{columns} // croak 'columns hashref required';
    croak 'columns must be a hashref' unless ref($cols) eq 'HASH';

    my @names = $args{order} ? @{ $args{order} } : sort keys %$cols;
    my $nrows;
    my %store;
    for my $name (@names) {
        croak "Missing column '$name' in columns hashref" unless exists $cols->{$name};
        my $len = _col_len($cols->{$name});
        if (!defined $nrows) {
            $nrows = $len;
        } elsif ($len != $nrows) {
            croak "Column '$name' length ($len) does not match table nrows ($nrows)";
        }
        $store{$name} = $cols->{$name};
    }
    return bless {
        columns => \%store,
        order   => \@names,
        nrows   => $nrows // 0,
    }, $class;
}

sub from_rows {
    my ($class, $rows, %opts) = @_;
    croak 'rows arrayref required' unless ref($rows) eq 'ARRAY';
    return $class->new(columns => {}, order => []) unless @$rows;

    my @names = $opts{columns}
        ? @{ $opts{columns} }
        : sort keys %{ $rows->[0] };

    my %cols;
    for my $name (@names) {
        my @vals = map { $_->{$name} } @$rows;
        my $all_num = 1;
        for my $v (@vals) {
            if (!defined $v || ref($v) || !looks_like_number($v)) {
                $all_num = 0;
                last;
            }
        }
        $cols{$name} = $all_num ? double(\@vals) : \@vals;
    }
    return $class->new(columns => \%cols, order => \@names);
}

sub from_jsonl {
    my ($class, $path, %opts) = @_;
    croak 'path is required' unless defined $path && -f $path;
    open my $fh, '<:raw', $path or croak "Cannot open $path: $!";
    my @rows;
    while (my $line = <$fh>) {
        next unless $line =~ /\S/;
        push @rows, decode_json($line);
    }
    close $fh;
    return $class->from_rows(\@rows, %opts);
}

sub from_parquet {
    my ($class, $path, %opts) = @_;
    croak 'path is required' unless defined $path && -f $path;
    require PDL::IO::Arrow;
    my $cols = PDL::IO::Arrow::rparquet($path, %opts);
    return $class->new(columns => $cols);
}

sub from_duckdb {
    my ($class, $conn, $sql) = @_;
    croak 'DuckDB connection and SQL query required' unless defined $conn && defined $sql;
    my $cols = $conn->query_pdl($sql);
    return $class->new(columns => $cols);
}

sub nrows        { $_[0]->{nrows} }
sub ncols        { scalar @{ $_[0]->{order} } }
sub column_names { return @{ $_[0]->{order} } }

sub col {
    my ($self, $name) = @_;
    croak "Unknown column '$name'" unless exists $self->{columns}{$name};
    return $self->{columns}{$name};
}

sub row {
    my ($self, $idx) = @_;
    croak "Row index $idx out of bounds" if $idx < 0 || $idx >= $self->{nrows};
    my %r;
    for my $name (@{ $self->{order} }) {
        my $v = $self->{columns}{$name};
        $r{$name} = (blessed($v) && $v->isa('PDL')) ? $v->at($idx) : $v->[$idx];
    }
    return \%r;
}

sub _slice_indices {
    my ($self, $indices) = @_;
    my %new_cols;
    my $pdl_idx = @$indices ? long($indices) : undef;
    for my $name (@{ $self->{order} }) {
        my $v = $self->{columns}{$name};
        if (blessed($v) && $v->isa('PDL')) {
            $new_cols{$name} = defined $pdl_idx
                ? $v->index($pdl_idx)->sever
                : zeroes($v->type, 0);
        } else {
            $new_cols{$name} = [ map { $v->[$_] } @$indices ];
        }
    }
    return ref($self)->new(columns => \%new_cols, order => [ @{ $self->{order} } ]);
}

sub select {
    my ($self, @cols) = @_;
    croak 'At least one column required for select' unless @cols;
    my %new_cols;
    for my $name (@cols) {
        croak "Unknown column '$name'" unless exists $self->{columns}{$name};
        $new_cols{$name} = $self->{columns}{$name};
    }
    return ref($self)->new(columns => \%new_cols, order => \@cols);
}

sub head {
    my ($self, $n) = @_;
    $n //= 5;
    $n = $self->{nrows} if $n > $self->{nrows};
    $n = 0 if $n < 0;
    return $self->_slice_indices($n > 0 ? [ 0 .. ($n - 1) ] : []);
}

sub filter {
    my ($self, $pred) = @_;
    croak 'filter requires a coderef predicate' unless ref($pred) eq 'CODE';
    my @keep;
    for my $i (0 .. ($self->{nrows} - 1)) {
        push @keep, $i if $pred->($self->row($i), $i);
    }
    return $self->_slice_indices(\@keep);
}

sub with_column {
    my ($self, $name, $spec) = @_;
    croak 'column name required' unless defined $name && length $name;
    my $val = ref($spec) eq 'CODE' ? $spec->($self) : $spec;
    my %new_cols = %{ $self->{columns} };
    $new_cols{$name} = $val;
    my @order = @{ $self->{order} };
    push @order, $name unless grep { $_ eq $name } @order;
    return ref($self)->new(columns => \%new_cols, order => \@order);
}

sub sort_by {
    my ($self, $col_name, %opts) = @_;
    my $v    = $self->col($col_name);
    my $desc = $opts{descending} ? 1 : 0;
    my $n    = $self->{nrows};
    return $self if $n <= 1;

    my @idx;
    if (blessed($v) && $v->isa('PDL')) {
        my @vals = $v->list;
        @idx = sort { $desc ? ($vals[$b] <=> $vals[$a]) : ($vals[$a] <=> $vals[$b]) } (0 .. ($n - 1));
    } else {
        @idx = sort {
            my ($va, $vb) = ($v->[$a] // '', $v->[$b] // '');
            $desc ? ($vb cmp $va) : ($va cmp $vb);
        } (0 .. ($n - 1));
    }
    return $self->_slice_indices(\@idx);
}

sub group_by {
    my ($self, $key_col, %aggs) = @_;
    my $kv = $self->col($key_col);
    my %groups;
    my @key_order;
    for my $i (0 .. ($self->{nrows} - 1)) {
        my $k = (blessed($kv) && $kv->isa('PDL')) ? $kv->at($i) : ($kv->[$i] // '');
        if (!exists $groups{$k}) {
            $groups{$k} = [];
            push @key_order, $k;
        }
        push @{ $groups{$k} }, $i;
    }

    my @rows;
    for my $k (@key_order) {
        my $idxs = $groups{$k};
        my %row  = ( $key_col => $k );
        for my $out_col (sort keys %aggs) {
            my ($op, $src_col) = @{ $aggs{$out_col} };
            if ($op eq 'count') {
                $row{$out_col} = scalar(@$idxs);
                next;
            }
            my $sv = $self->col($src_col);
            my $sub_pdl = (blessed($sv) && $sv->isa('PDL'))
                ? $sv->index(long($idxs))->double
                : double([ map { $sv->[$_] } @$idxs ]);
            if ($op eq 'sum')  { $row{$out_col} = $sub_pdl->sum->sclr; }
            elsif ($op eq 'mean') { $row{$out_col} = $sub_pdl->avg->sclr; }
            elsif ($op eq 'min')  { $row{$out_col} = $sub_pdl->min->sclr; }
            elsif ($op eq 'max')  { $row{$out_col} = $sub_pdl->max->sclr; }
            else { croak "Unsupported aggregation op '$op'"; }
        }
        push @rows, \%row;
    }
    return ref($self)->from_rows(\@rows, columns => [ $key_col, sort keys %aggs ]);
}

sub split {
    my ($self, %opts) = @_;
    my $ratio = $opts{ratio} // 0.8;
    croak 'ratio must be in (0, 1)' unless $ratio > 0 && $ratio < 1;
    my $n = $self->{nrows};
    my @idx = (0 .. ($n - 1));
    if (defined $opts{seed}) {
        srand($opts{seed});
        for (my $i = $#idx; $i > 0; --$i) {
            my $j = int(rand($i + 1));
            @idx[$i, $j] = @idx[$j, $i];
        }
    }
    my $cut = int($n * $ratio);
    return (
        $self->_slice_indices([ @idx[0 .. ($cut - 1)] ]),
        $self->_slice_indices([ @idx[$cut .. $#idx] ]),
    );
}

# Returns contiguous 2-D (features, rows) PDL ndarray for MLPack/XGBoost/ONNX/TensorRT
sub to_pdl {
    my ($self, @cols) = @_;
    @cols = @{ $self->{order} } unless @cols;
    croak 'At least one column required for to_pdl' unless @cols;
    croak 'Cannot convert empty DataFrame to 2-D PDL' unless $self->{nrows} > 0;

    my @vecs;
    for my $name (@cols) {
        my $v = $self->col($name);
        my $p = (blessed($v) && $v->isa('PDL')) ? $v->float : float($v);
        push @vecs, $p->flat;
    }
    # PDL::cat(@vecs) -> (rows, features); transpose -> (features, rows)
    my $mat = @vecs == 1 ? $vecs[0]->dummy(0, 1) : PDL::cat(@vecs)->transpose;
    return $mat->sever;
}

1;

__END__

=head1 NAME

PDL::ML::DataFrame - Columnar DataFrame with PDL matrix handoff

=head1 DESCRIPTION

Provides columnar table operations (C<select>, C<filter>, C<with_column>,
C<sort_by>, C<group_by>, C<split>, C<head>) over 1-D L<PDL> ndarrays and UTF-8
string arrayrefs, with loaders for JSONL, Parquet (via L<PDL::IO::Arrow>), and
DuckDB (via L<PDL::IO::DuckDB>), plus C<to_pdl(@cols)> producing contiguous
2-D C<(features, rows)> float32 ndarrays for C<PDL::ML::Engine::*>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
