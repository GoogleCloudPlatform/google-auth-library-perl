use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'DBD::BigQuery',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    VERSION_FROM     => 'lib/DBD/BigQuery.pm',
    ABSTRACT_FROM    => 'lib/DBD/BigQuery.pm',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.012',
    PREREQ_PM        => {
        'DBI'          => '1.630',
        'Google::Auth' => '0.15',
        'HTTP::Tiny'   => '0.076',
        'JSON::PP'     => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/GoogleCloudPlatform/google-auth-library-perl.git',
                web  => 'https://github.com/GoogleCloudPlatform/google-auth-library-perl',
            },
            bugtracker => {
                web => 'https://github.com/GoogleCloudPlatform/google-auth-library-perl/issues',
            },
        },
    },
);
