use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'DBI::EventLoop::EV',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    VERSION_FROM     => 'lib/DBI/EventLoop/EV.pm',
    ABSTRACT_FROM    => 'lib/DBI/EventLoop/EV.pm',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.014',
    PREREQ_PM        => {
        'DBI'    => '1.657',
        'EV'     => '0',
        'parent' => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
);
