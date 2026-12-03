# DBI::EventLoop::IO::Async

`IO::Async` backend for `DBI::EventLoop`.

```perl
use DBI qw(:async);
use IO::Async::Loop;
use DBI::EventLoop::IO::Async;

my $loop = IO::Async::Loop->new();
my $el   = DBI::EventLoop::IO::Async->new(loop => $loop);
my $dbh  = DBI->connect($dsn, $user, $pass, { RaiseError => 1, Async => $el });

my $sth  = $dbh->prepare('SELECT id, name FROM users');
$sth->execute();

my $done = 0;
my $drain;
$drain = sub {
    my ($h, $rv, $err) = @_;
    die $err if defined $err;
    while (my $row = $sth->fetch_async_row()) {
        if (DBI::is_wouldblock($row)) {
            $el->on_ready($drain);
            return;
        }
        # process @$row
    }
    $done = 1;
    undef $drain;
    $loop->stop();
};

if ($dbh->{AsyncWantRead} || $dbh->{AsyncWantWrite}) {
    $el->on_ready($drain);
}
else {
    $drain->($dbh, 1, undef);
}
$loop->run() unless $done;
```
