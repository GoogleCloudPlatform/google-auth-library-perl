# DBD::Datastore

A Perl [DBI](https://metacpan.org/pod/DBI) driver for **Google Cloud Datastore** using the Datastore v1 GQL `RunQuery` API, with support for synchronous queries and non-blocking `DBI :async` HTTP/2 multiplexing.

## Synopsis

```perl
use DBI;

my $dbh = DBI->connect(
    'dbi:Datastore:project=my-project;namespace=prod;database=(default)',
    '', '',
    { RaiseError => 1, AutoCommit => 1 },
);

my $sth = $dbh->prepare('SELECT * FROM Task WHERE done = @1');
$sth->execute(0);
while (my $row = $sth->fetchrow_hashref) {
    print $row->{description}, "\n";
}
$dbh->disconnect;
```

## License

Apache License 2.0.
