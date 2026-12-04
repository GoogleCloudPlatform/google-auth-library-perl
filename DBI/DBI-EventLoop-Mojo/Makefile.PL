use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'DBI::EventLoop::Mojo',
    AUTHOR           => 'C.J. Collier <cjac@google.com>',
    VERSION_FROM     => 'lib/DBI/EventLoop/Mojo.pm',
    ABSTRACT_FROM    => 'lib/DBI/EventLoop/Mojo.pm',
    LICENSE          => 'apache_2_0',
    MIN_PERL_VERSION => '5.014',
    PREREQ_PM        => {
        'Carp'         => '0',
        'DBI'          => '1.657',
        'Mojo::IOLoop' => '0',
        'parent'       => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
);
