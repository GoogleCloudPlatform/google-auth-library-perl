# DBI::EventLoop::Mojo

`Mojo::IOLoop` backend for `DBI::EventLoop`.

```perl
use DBI qw(:async);
use DBI::EventLoop::Mojo;
use Mojo::IOLoop;

my $el  = DBI::EventLoop::Mojo->new;
my $dbh = DBI->connect($dsn, $user, $pass, { RaiseError => 1, Async => $el });

my $sth  = $dbh->prepare('SELECT id, name FROM users');
$sth->execute();

my $done = 0;
my $drain;
$drain = sub {
    my ($h, $rv, $err) = @_;
    if (defined $err) {
        $done = 1;
        undef $drain;
        Mojo::IOLoop->stop if Mojo::IOLoop->is_running;
        die $err;
    }
    while (my $row = $sth->fetch_async_row) {
        # process @$row
    }
    if (DBI::is_wouldblock($sth)) {
        $el->on_ready($drain);
        return;
    }
    $done = 1;
    undef $drain;
    Mojo::IOLoop->stop if Mojo::IOLoop->is_running;
};

if ($dbh->{AsyncWantRead} || $dbh->{AsyncWantWrite}) {
    $el->on_ready($drain);
}
else {
    $drain->($dbh, 1, undef);
}
Mojo::IOLoop->start unless $done;
```
