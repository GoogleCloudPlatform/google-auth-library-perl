use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'DBI::EventLoop::IO::Async',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    VERSION_FROM     => 'lib/DBI/EventLoop/IO/Async.pm',
    ABSTRACT_FROM    => 'lib/DBI/EventLoop/IO/Async.pm',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.014',
    PREREQ_PM        => {
        'Carp'      => '0',
        'DBI'       => '1.657',
        'IO::Async' => '0',
        'parent'    => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
);
