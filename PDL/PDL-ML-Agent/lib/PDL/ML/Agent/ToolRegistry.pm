package PDL::ML::Agent::ToolRegistry;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);

our $VERSION = '0.001';

sub new {
    my ($class, %args) = @_;
    return bless {
        tools         => {},
        approval_hook => $args{approval_hook},
        max_output    => $args{max_output} // 16384,
    }, $class;
}

sub register {
    my ($self, %spec) = @_;
    my $name = $spec{name} or croak 'tool name required';
    my $exec = $spec{execute} or croak 'execute coderef required';
    $self->{tools}{$name} = {
        name         => $name,
        description  => $spec{description}  // '',
        input_schema => $spec{input_schema} // { type => 'object', properties => {} },
        mutating     => $spec{mutating}     ? 1 : 0,
        execute      => $exec,
    };
    return $self;
}

sub schemas {
    my ($self) = @_;
    return [
        map {
            my $t = $self->{tools}{$_};
            {
                name         => $t->{name},
                description  => $t->{description},
                input_schema => $t->{input_schema},
            };
        } sort keys %{ $self->{tools} }
    ];
}

sub execute {
    my ($self, $name, $args, $ctx) = @_;
    my $tool = $self->{tools}{$name};
    return { ok => 0, error => "Unknown tool '$name'" } unless $tool;

    if ($tool->{mutating} && $self->{approval_hook}) {
        my $approved = $self->{approval_hook}->($name, $args // {});
        return { ok => 0, error => "Tool '$name' denied by approval hook" } unless $approved;
    }

    my ($res, $err);
    {
        local $@;
        $res = eval { $tool->{execute}->($args // {}, $ctx) };
        $err = $@;
    }
    if ($err) {
        return { ok => 0, error => '' . $err };
    }
    if (!ref($res) && defined($res) && length($res) > $self->{max_output}) {
        $res = substr($res, 0, $self->{max_output}) . "\n...[truncated]";
    }
    return { ok => 1, output => $res };
}

sub register_core_tools {
    my ($self) = @_;
    $self->register(
        name         => 'read_file',
        description  => 'Read a text file',
        mutating     => 0,
        input_schema => {
            type       => 'object',
            properties => { path => { type => 'string' } },
            required   => [ 'path' ],
        },
        execute      => sub {
            my ($args) = @_;
            my $path = $args->{path} or croak 'path required';
            open my $fh, '<:raw', $path or croak "Cannot open $path: $!";
            local $/;
            my $c = <$fh>;
            close $fh;
            return $c;
        },
    );
    $self->register(
        name         => 'write_file',
        description  => 'Write a text file',
        mutating     => 1,
        input_schema => {
            type       => 'object',
            properties => {
                path    => { type => 'string' },
                content => { type => 'string' },
            },
            required   => [ 'path', 'content' ],
        },
        execute      => sub {
            my ($args) = @_;
            my $path = $args->{path} or croak 'path required';
            open my $fh, '>:raw', $path or croak "Cannot write $path: $!";
            print {$fh} ($args->{content} // '');
            close $fh;
            return 'ok';
        },
    );
    return $self;
}

1;
