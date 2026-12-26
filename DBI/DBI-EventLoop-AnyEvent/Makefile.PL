use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'DBI::EventLoop::AnyEvent',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    VERSION_FROM     => 'lib/DBI/EventLoop/AnyEvent.pm',
    ABSTRACT_FROM    => 'lib/DBI/EventLoop/AnyEvent.pm',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.014',
    PREREQ_PM        => {
        'AnyEvent' => '0',
        'DBI'      => '1.657',
        'parent'   => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
);
