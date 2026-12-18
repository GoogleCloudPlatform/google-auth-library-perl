#!/usr/bin/perl
use strict;
use warnings;
use Test::More;
use Google::gRPC::Server::StreamContext;
use Google::gRPC::Framing;
use Protocol::HTTP2::Server;

# Test basic StreamContext creation
subtest 'basic creation' => sub {
    # Use a real Protocol::HTTP2::Server as session
    my $session = Protocol::HTTP2::Server->new();
    
    my $ctx = Google::gRPC::Server::StreamContext->new(
        session    => $session,
        stream_id  => 1,
        max_queue_size => 100,
    );
    
    ok($ctx, 'StreamContext created');
    is($ctx->max_queue_size, 100, 'max_queue_size default');
    ok(!$ctx->_closed, 'not closed initially');
    is(scalar @{$ctx->_recv_queue}, 0, 'recv_queue initially empty');
    is($ctx->_recv_queue_size, 0, 'recv_queue_size initially 0');
    is($ctx->_data_callback_added, 0, 'data_callback not added yet');
};

# Test recv_message returns undef when no data
subtest 'recv_message_no_data' => sub {
    my $session = Protocol::HTTP2::Server->new();
    
    my $ctx = Google::gRPC::Server::StreamContext->new(
        session    => $session,
        stream_id  => 1,
        max_queue_size => 100,
    );
    
    # Should return undef when no data available
    my $msg = $ctx->recv_message();
    ok(!defined $msg, 'recv_message returns undef when no data');
};

# Test recv_message with gRPC-framed data
subtest 'recv_message_with_data' => sub {
    my $session = Protocol::HTTP2::Server->new();
    
    my $ctx = Google::gRPC::Server::StreamContext->new(
        session    => $session,
        stream_id  => 1,
        max_queue_size => 100,
    );
    
    # Create a gRPC-framed message
    my $msg = "test message content";
    my $framed = Google::gRPC::Framing::pack_frame($msg);
    
    # Simulate receiving data
    $ctx->_recv_queue([$framed]);
    $ctx->_recv_queue_size(length($framed));
    
    # Should decode and return the message
    my $result = $ctx->recv_message();
    is($result, $msg, 'recv_message returns decoded message');
    ok($ctx->_data_callback_added, 'data_callback added after recv_message');
};

# Test recv_message croaks on closed stream
subtest 'recv_message_closed' => sub {
    my $session = Protocol::HTTP2::Server->new();
    
    my $ctx = Google::gRPC::Server::StreamContext->new(
        session    => $session,
        stream_id  => 1,
        max_queue_size => 100,
    );
    
    $ctx->_closed(1);
    eval { $ctx->recv_message(); };
    like($@, qr/Stream already closed/, 'recv_message croaks on closed stream');
};

# Test send_message returns success
subtest 'send_message' => sub {
    my $session = Protocol::HTTP2::Server->new();
    
    my $ctx = Google::gRPC::Server::StreamContext->new(
        session    => $session,
        stream_id  => 1,
        max_queue_size => 100,
    );
    
    my $msg = "test message";
    my $result = $ctx->send_message($msg);
    is($result, 1, 'send_message returns 1 on success');
};

# Test send_message croaks on closed stream
subtest 'send_message_closed' => sub {
    my $session = Protocol::HTTP2::Server->new();
    
    my $ctx = Google::gRPC::Server::StreamContext->new(
        session    => $session,
        stream_id  => 1,
        max_queue_size => 100,
    );
    
    $ctx->_closed(1);
    eval { $ctx->send_message('test'); };
    like($@, qr/Stream already closed/, 'send_message croaks on closed stream');
};

# Test finish
subtest 'finish' => sub {
    my $session = Protocol::HTTP2::Server->new();
    
    my $ctx = Google::gRPC::Server::StreamContext->new(
        session    => $session,
        stream_id  => 1,
        max_queue_size => 100,
    );
    
    my $result = $ctx->finish();
    is($result, 1, 'finish returns 1 on success');
    ok($ctx->_closed, 'closed after finish');
};

# Test abort
subtest 'abort' => sub {
    my $session = Protocol::HTTP2::Server->new();
    
    my $ctx = Google::gRPC::Server::StreamContext->new(
        session    => $session,
        stream_id  => 1,
        max_queue_size => 100,
    );
    
    my $result = $ctx->abort(13, 'error message');
    is($result, 1, 'abort returns 1 on success');
    ok($ctx->_closed, 'closed after abort');
};

subtest 'HTTP/2 initial headers before DATA and Trailers-Only framing' => sub {
    my @events;
    my $mock_con = bless {}, 'MockH2Con';
    {
        no warnings 'redefine';
        *MockH2Con::send_headers = sub {
            my ($self, $sid, $hdrs, $end) = @_;
            push @events, [ 'headers', $sid, [ @$hdrs ], $end ];
        };
        *MockH2Con::send_data = sub {
            my ($self, $sid, $data, $end) = @_;
            push @events, [ 'data', $sid, $data, $end ];
        };
    }

    # Case 1: send_message emits initial :status 200 headers before first DATA
    my $ctx1 = Google::gRPC::Server::StreamContext->new(
        session        => { con => $mock_con },
        stream_id      => 3,
        max_queue_size => 100,
    );
    $ctx1->send_message('hello');
    $ctx1->send_message('world');
    $ctx1->finish();

    is(scalar(@events), 4, 'initial headers + 2 DATA frames + trailers');
    is($events[0][0], 'headers', 'first frame is HEADERS');
    is($events[0][3], 0, 'initial HEADERS has end_stream=0');
    my %h0 = @{ $events[0][2] };
    is($h0{':status'},      '200',              'initial :status is 200');
    is($h0{'content-type'}, 'application/grpc', 'initial content-type is application/grpc');
    is($events[1][0], 'data', 'second frame is DATA');
    is($events[2][0], 'data', 'third frame is DATA');
    is($events[3][0], 'headers', 'fourth frame is trailing HEADERS');
    is($events[3][3], 1, 'trailing HEADERS has end_stream=1');

    # Case 2: Trailers-Only response includes :status and content-type
    @events = ();
    my $ctx2 = Google::gRPC::Server::StreamContext->new(
        session        => { con => $mock_con },
        stream_id      => 5,
        max_queue_size => 100,
    );
    $ctx2->finish();

    is(scalar(@events), 1, 'Trailers-Only emits single HEADERS frame');
    is($events[0][0], 'headers', 'Trailers-Only frame is HEADERS');
    is($events[0][3], 1, 'Trailers-Only has end_stream=1');
    my %h1 = @{ $events[0][2] };
    is($h1{':status'},      '200',              'Trailers-Only :status is 200');
    is($h1{'content-type'}, 'application/grpc', 'Trailers-Only content-type is application/grpc');
    is($h1{'grpc-status'},  '0',                'Trailers-Only grpc-status is 0');
    is($h1{'grpc-message'}, 'OK',               'Trailers-Only grpc-message is OK');
};

done_testing();
