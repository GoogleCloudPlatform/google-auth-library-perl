# DBI::EventLoop::Coro

Cooperative stackful-coroutine `DBI::EventLoop` backend built on `Coro` and `Coro::AnyEvent`.

```perl
use DBI qw(:async);
use DBI::EventLoop::Coro;
use Coro;

my $dbh = DBI->connect($dsn, $user, $pass, { RaiseError => 1, Async => 1 });
my $sth = $dbh->prepare('SELECT id, name FROM users');
$sth->execute();
while (my @row = $sth->fetchrow_array) {
    ...
}
```
