# DBI::EventLoop::IO::Async

`IO::Async` backend for `DBI::EventLoop`.

```perl
use DBI qw(:async);
use IO::Async::Loop;
use DBI::EventLoop::IO::Async;

my $loop = IO::Async::Loop->new();
my $el   = DBI::EventLoop::IO::Async->new(loop => $loop);
my $dbh  = DBI->connect($dsn, $user, $pass, { RaiseError => 1, Async => $el });

my $sth = $dbh->prepare('SELECT id, name FROM users');
$sth->execute();
if ($dbh->{AsyncWantRead}) {
    $el->on_ready(sub {
        my ($rv, $err) = @_;
        die $err if defined $err;
        while (my $row = $sth->fetch_async_row()) {
            last if DBI::is_wouldblock($row);
            ...
        }
        $loop->stop();
    });
}
$loop->run();
```
