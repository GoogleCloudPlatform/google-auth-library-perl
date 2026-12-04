use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'DBI::EventLoop::Coro',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    VERSION_FROM     => 'lib/DBI/EventLoop/Coro.pm',
    ABSTRACT_FROM    => 'lib/DBI/EventLoop/Coro.pm',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.014',
    PREREQ_PM        => {
        'AnyEvent'       => '0',
        'Coro'           => '0',
        'Coro::AnyEvent' => '0',
        'DBI'            => '1.657',
        'parent'         => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
);
