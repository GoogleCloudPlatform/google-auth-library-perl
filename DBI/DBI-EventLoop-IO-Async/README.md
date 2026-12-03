# DBI::EventLoop::IO::Async

`IO::Async` backend for `DBI::EventLoop`.

```perl
use DBI qw(:async);
use IO::Async::Loop;
use DBI::EventLoop::IO::Async ':no_register';

my $loop = IO::Async::Loop->new();
DBI::EventLoop::IO::Async->register(loop => $loop, yield => 1);

my $dbh = DBI->connect($dsn, $user, $pass, { RaiseError => 1, Async => 1 });
my $rows = $dbh->selectall_arrayref('SELECT id, name FROM users');
```
