use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'DBD::Spanner',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    VERSION_FROM     => 'lib/DBD/Spanner.pm',
    ABSTRACT_FROM    => 'lib/DBD/Spanner.pm',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.014',
    PREREQ_PM        => {
        'DBI'                              => '1.656',
        'Google::Cloud::Spanner::V1'       => '0.061',
        'Scalar::Util'                     => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/c9h/DBD-Spanner.git',
                web  => 'https://github.com/c9h/DBD-Spanner',
            },
        },
    },
);
