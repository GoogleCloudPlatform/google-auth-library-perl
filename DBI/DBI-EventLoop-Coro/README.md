# DBI::EventLoop::Coro

`Coro` + `Coro::AnyEvent` cooperative yielding backend for `DBI::EventLoop`.

```perl
use DBI qw(:async);
use DBI::EventLoop::Coro;
use Coro;

my $dbh = DBI->connect($dsn, $user, $pass, {
    RaiseError => 1,
    Async      => DBI::EventLoop::Coro->new,
});

my $rows = $dbh->selectall_arrayref('SELECT id, name FROM users');
```
