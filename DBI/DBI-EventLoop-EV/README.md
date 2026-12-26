# DBI::EventLoop::EV

`EV` backend for `DBI::EventLoop`.

```perl
use DBI qw(:async);
use DBI::EventLoop::EV;
use EV;

my $el  = DBI::EventLoop::EV->new;
my $dbh = DBI->connect($dsn, $user, $pass, { RaiseError => 1, Async => $el });

my $sth = $dbh->prepare('SELECT id, name FROM users');
$sth->execute();
if ($dbh->{AsyncWantRead} || $dbh->{AsyncWantWrite}) {
    $el->on_ready(sub { my ($h, $rv, $err) = @_; die $err if defined $err; EV::break(); });
    EV::run();
}
```
