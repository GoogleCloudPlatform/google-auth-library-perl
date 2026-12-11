#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);
use JSON::PP qw(encode_json);
use PDL::LiteF;
use PDL::ML::DataFrame;

subtest 'DataFrame construction, select, filter, with_column, sort_by' => sub {
    my $df = PDL::ML::DataFrame->new(
        columns => {
            group => [ 'b', 'a', 'b', 'a' ],
            x     => float([ 1.0, 2.0, 3.0, 4.0 ]),
            y     => float([ 10.0, 20.0, 30.0, 40.0 ]),
        },
        order => [ 'group', 'x', 'y' ],
    );
    is($df->nrows, 4, 'nrows == 4');
    is($df->ncols, 3, 'ncols == 3');
    is_deeply([ $df->column_names ], [ 'group', 'x', 'y' ], 'column order preserved');

    my $sub = $df->select('x', 'y')->head(2);
    is($sub->nrows, 2, 'head(2) slices to 2 rows');
    is_deeply([ $sub->column_names ], [ 'x', 'y' ], 'select narrows columns');

    my $f = $df->filter(sub { $_[0]->{x} >= 2.0 });
    is($f->nrows, 3, 'filter keeps 3 rows');

    my $w = $df->with_column('z', sub { $_[0]->col('x') + $_[0]->col('y') });
    ok(abs($w->col('z')->at(3) - 44.0) < 1e-5, 'with_column computes vectorized PDL column');

    my $s = $df->sort_by('x', descending => 1);
    ok(abs($s->col('x')->at(0) - 4.0) < 1e-5, 'sort_by descending numeric');

    my $sg = $df->sort_by('group');
    is($sg->col('group')->[0], 'a', 'sort_by ascending string');
};

subtest 'group_by, split, to_pdl, and JSONL loader' => sub {
    my ($fh, $jsonl) = tempfile(SUFFIX => '.jsonl', UNLINK => 1);
    for my $r (
        { grp => 'a', f1 => 1.0, f2 => 2.0 },
        { grp => 'b', f1 => 3.0, f2 => 4.0 },
        { grp => 'a', f1 => 5.0, f2 => 6.0 },
        { grp => 'b', f1 => 7.0, f2 => 8.0 },
    ) {
        print {$fh} encode_json($r) . "\n";
    }
    close $fh;

    my $df = PDL::ML::DataFrame->from_jsonl($jsonl);
    is($df->nrows, 4, 'from_jsonl loaded 4 rows');

    my $agg = $df->group_by('grp', n => [ 'count' ], sum_f1 => [ 'sum', 'f1' ], mean_f2 => [ 'mean', 'f2' ]);
    is($agg->nrows, 2, 'group_by produced 2 groups');
    is($agg->row(0)->{n}, 2, 'group a count == 2');
    ok(abs($agg->row(0)->{sum_f1} - 6.0) < 1e-5, 'group a sum_f1 == 6.0');
    ok(abs($agg->row(1)->{mean_f2} - 6.0) < 1e-5, 'group b mean_f2 == 6.0');

    my ($tr, $te) = $df->split(ratio => 0.75, seed => 42);
    is($tr->nrows, 3, 'train split has 3 rows');
    is($te->nrows, 1, 'test split has 1 row');

    my $mat = $df->to_pdl('f1', 'f2');
    is_deeply([ $mat->dims ], [ 2, 4 ], 'to_pdl returns (features=2, rows=4)');
    ok(abs($mat->at(0, 2) - 5.0) < 1e-5, 'to_pdl(0, 2) == f1[2] == 5.0');
    ok(abs($mat->at(1, 3) - 8.0) < 1e-5, 'to_pdl(1, 3) == f2[3] == 8.0');
};

subtest 'DataFrame error paths' => sub {
    eval { PDL::ML::DataFrame->new(columns => { a => [1, 2], b => [1] }) };
    like($@, qr/does not match table nrows/, 'mismatched column lengths croak');

    my $df = PDL::ML::DataFrame->new(columns => { a => float([1, 2]) });
    eval { $df->col('missing') };
    like($@, qr/Unknown column/, 'unknown column croaks');

    eval { $df->split(ratio => 1.5) };
    like($@, qr/ratio must be in \(0, 1\)/, 'invalid split ratio croaks');

    my $empty = PDL::ML::DataFrame->new(columns => { a => zeroes(float, 0) });
    eval { $empty->to_pdl('a') };
    like($@, qr/empty DataFrame/, 'to_pdl on empty DataFrame croaks');
};

done_testing();
