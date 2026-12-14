# DBD::BigQuery

A Perl [DBI](https://metacpan.org/pod/DBI) driver for **Google Cloud BigQuery** using the BigQuery REST API v2 and `Google::Auth` (Application Default Credentials / OAuth 2.0).

## Synopsis

```perl
use DBI;

my $dbh = DBI->connect(
    'dbi:BigQuery:project=my-gcp-project;dataset=my_dataset;location=US',
    '', '',
    { RaiseError => 1, AutoCommit => 1 },
);

my $sth = $dbh->prepare('SELECT name, count FROM `my-gcp-project.my_dataset.events` WHERE count > ?');
$sth->execute(10);
while (my $row = $sth->fetchrow_hashref) {
    printf "%s: %d\n", $row->{name}, $row->{count};
}
$dbh->disconnect;
```

## License

Apache License 2.0.
