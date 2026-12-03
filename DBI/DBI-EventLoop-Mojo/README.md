# DBI::EventLoop::Mojo

`Mojo::IOLoop` backend for `DBI::EventLoop`.

```perl
use DBI qw(:async);
use DBI::EventLoop::Mojo yield => 1;

my $dbh = DBI->connect($dsn, $user, $pass, { RaiseError => 1, Async => 1 });
my $sth = $dbh->prepare('SELECT id, name FROM users');
$sth->execute();
while (my @row = $sth->fetchrow_array) {
    ...
}
```
