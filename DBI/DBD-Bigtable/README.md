# DBD::Bigtable

A Perl [DBI](https://metacpan.org/pod/DBI) driver for **Google Cloud Bigtable** using the Bigtable v2 GoogleSQL `ExecuteQuery` gRPC API, with support for synchronous queries and non-blocking `DBI :async` HTTP/2 multiplexing.

## Synopsis

```perl
use DBI;

my $dbh = DBI->connect(
    'dbi:Bigtable:project=my-project;instance=my-instance;app_profile=default',
    '', '',
    { RaiseError => 1, AutoCommit => 1 },
);

my $sth = $dbh->prepare('SELECT _key, cf["col"] FROM my_table WHERE _key > @k');
$sth->execute('row-001');
while (my $row = $sth->fetchrow_hashref) {
    print $row->{_key}, "\n";
}
$dbh->disconnect;
```

## License

Apache License 2.0.
