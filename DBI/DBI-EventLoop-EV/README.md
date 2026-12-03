# DBI::EventLoop::EV

`EV` event-loop backend for `DBI::EventLoop`.

```perl
use DBI qw(:async);
use DBI::EventLoop::EV yield => 1;

my $dbh = DBI->connect($dsn, $user, $pass, { RaiseError => 1, Async => 1 });
my $rows = $dbh->selectall_arrayref('SELECT id, name FROM users');
```
