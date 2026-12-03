# DBI::EventLoop::AnyEvent

`AnyEvent` backend for `DBI::EventLoop`.

```perl
use DBI qw(:async);
use DBI::EventLoop::AnyEvent;
use AnyEvent;

my $el  = DBI::EventLoop::AnyEvent->new;
my $dbh = DBI->connect($dsn, $user, $pass, { RaiseError => 1, Async => $el });

my $sth = $dbh->prepare('SELECT id, name FROM users');
$sth->execute();
if ($dbh->{AsyncWantRead} || $dbh->{AsyncWantWrite}) {
    my $cv = AnyEvent->condvar;
    $el->on_ready(sub { my ($h, $rv, $err) = @_; $cv->send($rv, $err); });
    my ($rv, $err) = $cv->recv;
    die $err if defined $err;
}
```
