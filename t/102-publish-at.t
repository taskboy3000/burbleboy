use Modern::Perl '2018';

use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";

use Test2::V0;
use Template;
use TestHelper qw(setup_test_site teardown_test_site test_config);

use Burbleboy::Model::Post qw(parse_post);
use Burbleboy::Publish qw(
    incremental_publish_posts read_all_meta
    publish_front_page fill_body_for_top_n republish_source
);

Main();
exit;

sub Main {
    test_parse_valid_formats();
    test_parse_date_only_is_midnight();
    test_parse_month_name_formats();
    test_parse_ampm();
    test_parse_absent();
    test_parse_invalid_dies();
    test_future_deadline_skipped();
    test_force_does_not_override_deadline();
    test_past_deadline_publishes();
    test_already_published_not_republished();
    test_clock_crossing_publishes_without_file_change();
    test_aggregate_exclusion();
    test_republish_guard_dies_on_future();
    test_parse_draft_sentinel();
    test_parse_future_keyword_dies();
    test_draft_not_published();
    test_force_does_not_publish_draft();
    test_undraft_publishes();
    test_draft_excluded_from_front_page();
    test_republish_guard_dies_on_draft();
    done_testing();
}

# ---------------------------------------------------------------- helpers

sub _write_templates {
    my ( $dir ) = @_;

    open my $fh, '>', "$dir/layout.tt" or die "Cannot write layout.tt: $!";
    print $fh <<'EOF';
<!DOCTYPE html>
<html><body>[% content %]</body></html>
EOF
    close $fh;

    open $fh, '>', "$dir/single_post.tt"
        or die "Cannot write single_post.tt: $!";
    print $fh <<'EOF';
<article><h1>[% post.title %]</h1>
<!-- POST_BODY_START -->
<div class="body e-content">[% post.body %]</div>
<!-- POST_BODY_END -->
</article>
EOF
    close $fh;

    open $fh, '>', "$dir/front_page.tt"
        or die "Cannot write front_page.tt: $!";
    print $fh <<'EOF';
[% IF posts.size > 0 %]
[% FOREACH p = posts %]
<div class="post">[% p.title %]</div>
[% END %]
[% ELSE %]
<p class="no-posts">No posts</p>
[% END %]
EOF
    close $fh;
}

sub _make_tt {
    my ( $dir ) = @_;
    return Template->new( { INCLUDE_PATH => $dir, ABSOLUTE => 1 } );
}

sub _write_post {
    my ( $path, $title, $publish_at ) = @_;
    open my $fh, '>', $path or die "Cannot write $path: $!";
    print $fh "title: $title\n";
    print $fh "publish_at: $publish_at\n" if defined $publish_at;
    print $fh "\nBody of $title.\n";
    close $fh;
}

sub _meta_path {
    my ( $site, $pub_filename ) = @_;
    return "$site->{ publication_dir }/_burbleboy/$pub_filename.meta.json";
}

sub _parse_via_file {
    my ( $publish_at ) = @_;
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    my $source = "$site->{ source_dir }/2026y12m23d_09h00m00s-pat.md";
    _write_post( $source, 'Pat Post', $publish_at );
    my $post = eval { parse_post( $source, $config ) };
    my $err  = $@;
    teardown_test_site( $site );
    die $err if $err;
    return $post;
}

# ---------------------------------------------------------------- parsing

sub test_parse_valid_formats {
    my @cases = (
        [ '2026-12-23 09:30:00', '2026-12-23 09:30:00' ],
        [ '2026-12-23T09:30:00', '2026-12-23 09:30:00' ],
        [ '2026-12-23 09:30',    '2026-12-23 09:30:00' ],
        [ '2026-1-5 9:5',        '2026-01-05 09:05:00' ],
    );
    for my $case (@cases) {
        my ( $input, $want ) = @$case;
        my $post = _parse_via_file( $input );
        ok( defined $post->{ publish_at }, "parsed: $input" );
        is( $post->{ publish_at }->strftime( '%Y-%m-%d %H:%M:%S' ),
            $want, "value: $input -> $want" );
        require DateTime::TimeZone;
        is( $post->{ publish_at }->time_zone->name,
            DateTime::TimeZone->new( name => 'local' )->name,
            "timezone is system local: $input" );
    }
}

sub test_parse_date_only_is_midnight {
    my $post = _parse_via_file('2026-12-23');
    ok( defined $post->{ publish_at }, 'date-only parses' );
    is( $post->{ publish_at }->strftime( '%Y-%m-%d %H:%M:%S' ),
        '2026-12-23 00:00:00', 'date-only means start of day' );
}

sub test_parse_month_name_formats {
    my @cases = (
        [ '2026-Dec-23 09:30',      '2026-12-23 09:30:00' ],
        [ '2026-December-23',       '2026-12-23 00:00:00' ],
        [ 'Dec 23, 2026 09:30',     '2026-12-23 09:30:00' ],
        [ 'December 23, 2026',      '2026-12-23 00:00:00' ],
        [ 'Dec 23 2026',            '2026-12-23 00:00:00' ],
        [ '23 Dec 2026',            '2026-12-23 00:00:00' ],
        [ '2026-sept-5',            '2026-09-05 00:00:00' ],
        [ 'dec 23, 2026 12:15',     '2026-12-23 12:15:00' ],
    );
    for my $case (@cases) {
        my ( $input, $want ) = @$case;
        my $post = _parse_via_file( $input );
        is( $post->{ publish_at }->strftime( '%Y-%m-%d %H:%M:%S' ),
            $want, "month-name format: $input -> $want" );
    }
}

sub test_parse_ampm {
    my @cases = (
        [ 'December 23, 2026 9:30 AM',   '2026-12-23 09:30:00' ],
        [ 'December 23, 2026 9:30 PM',   '2026-12-23 21:30:00' ],
        [ '23 Dec 2026 11:30 PM',        '2026-12-23 23:30:00' ],
        [ 'dec 23, 2026 12:15 am',       '2026-12-23 00:15:00' ],
        [ 'Sept 5, 2027 12:00 PM',       '2027-09-05 12:00:00' ],
        [ 'Mar 5, 2027 12:30 AM',        '2027-03-05 00:30:00' ],
    );
    for my $case (@cases) {
        my ( $input, $want ) = @$case;
        my $post = _parse_via_file( $input );
        is( $post->{ publish_at }->strftime( '%Y-%m-%d %H:%M:%S' ),
            $want, "ampm format: $input -> $want" );
    }
}

sub test_parse_absent {
    my $post = _parse_via_file( undef );
    is( $post->{ publish_at }, undef, 'absent publish_at is undef' );
}

sub test_parse_invalid_dies {
    my @bad = (
        'tomorrow',
        '2026-02-30',          # impossible day
        '2026-13-01',          # impossible month
        '23/12/2026',          # wrong separator
        'Feb 30, 2026',        # impossible day, month name
        '2026-Dec-32',         # impossible day, month name
        'Nover 5, 2026',       # misspelled month
    );
    for my $input (@bad) {
        my $post = eval { _parse_via_file( $input ) };
        my $err  = $@;
        ok( !$post && $err, "dies on invalid: $input" );
        like( "$err", qr/Invalid publish_at/,
            "error mentions publish_at: $input" );
    }
}

# ------------------------------------------------------- deadline lifecycle

sub test_future_deadline_skipped {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    _write_post(
        "$site->{ source_dir }/2026y12m23d_09h00m00s-future.md",
        'Future Post', '2030-01-01 09:00:00'
    );

    my $result =
        incremental_publish_posts( $config, $tt, $site->{ source_dir } );
    is( scalar @$result, 0, 'future deadline: nothing published' );
    ok( !-e "$site->{ publication_dir }/2026y12m23d_09h00m00s-future.html",
        'future deadline: no html written' );
    ok(
        !-e _meta_path( $site, '2026y12m23d_09h00m00s-future.html' ),
        'future deadline: no meta written'
    );

    teardown_test_site( $site );
}

sub test_force_does_not_override_deadline {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    _write_post(
        "$site->{ source_dir }/2026y12m23d_09h00m00s-future.md",
        'Future Post', '2030-01-01 09:00:00'
    );

    my $result =
        incremental_publish_posts( $config, $tt, $site->{ source_dir }, 1 );
    is( scalar @$result, 0, '--force does not publish past a future deadline' );

    teardown_test_site( $site );
}

sub test_past_deadline_publishes {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    _write_post(
        "$site->{ source_dir }/2020y01m01d_00h00m00s-past.md",
        'Past Post', '2020-01-01 00:00:00'
    );

    my $result =
        incremental_publish_posts( $config, $tt, $site->{ source_dir } );
    is( scalar @$result, 1, 'past deadline: post published' );
    is( $result->[ 0 ]{ title }, 'Past Post', 'past deadline: correct title' );
    ok( -e $result->[ 0 ]{ publication_file },
        'past deadline: html exists' );
    ok( -e _meta_path( $site, '2020y01m01d_00h00m00s-past.html' ),
        'past deadline: meta exists' );

    teardown_test_site( $site );
}

sub test_already_published_not_republished {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    _write_post(
        "$site->{ source_dir }/2020y01m01d_00h00m00s-past.md",
        'Past Post', '2020-01-01 00:00:00'
    );

    my $first =
        incremental_publish_posts( $config, $tt, $site->{ source_dir } );
    is( scalar @$first, 1, 'first run publishes' );

    my $second =
        incremental_publish_posts( $config, $tt, $site->{ source_dir } );
    is( scalar @$second, 0,
        'second run does not republish (deadline already met)' );

    teardown_test_site( $site );
}

sub test_clock_crossing_publishes_without_file_change {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    require DateTime;
    my $deadline = DateTime->now( time_zone => 'local' )->add( seconds => 3 );
    my $deadline_str = $deadline->strftime( '%Y-%m-%d %H:%M:%S' );

    my $source = "$site->{ source_dir }/2026y12m23d_09h00m00s-cross.md";
    _write_post( $source, 'Crossing Post', $deadline_str );

    my $before =
        incremental_publish_posts( $config, $tt, $site->{ source_dir } );
    is( scalar @$before, 0, 'before deadline: skipped' );

    sleep 5;    # let the clock cross the deadline; file untouched

    my $after =
        incremental_publish_posts( $config, $tt, $site->{ source_dir } );
    is( scalar @$after, 1,
        'after clock crosses deadline: published with no file change' );

    teardown_test_site( $site );
}

# ------------------------------------------------------------- aggregates

sub test_aggregate_exclusion {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    _write_post(
        "$site->{ source_dir }/2020y01m01d_00h00m00s-past.md",
        'Past Post', '2020-01-01 00:00:00'
    );
    _write_post(
        "$site->{ source_dir }/2030y01m01d_00h00m00s-future.md",
        'Future Post', '2030-01-01 00:00:00'
    );

    incremental_publish_posts( $config, $tt, $site->{ source_dir } );

    my $all = read_all_meta( $config, 'post' );
    is( scalar @$all, 1, 'aggregate source: only the past post has meta' );
    is( $all->[ 0 ]{ title }, 'Past Post',
        'aggregate source: the past post is the one with meta' );

    fill_body_for_top_n( $all, $site->{ publication_dir }, 5 );
    publish_front_page( $config, $tt, $all );

    open my $fh, '<', "$site->{ publication_dir }/blog.html"
        or die "Cannot read blog.html: $!";
    local $/;
    my $html = <$fh>;
    close $fh;

    like( $html, qr/Past Post/,  'front page includes the past post' );
    unlike( $html, qr/Future Post/,
        'front page excludes the future-scheduled post' );

    teardown_test_site( $site );
}

# ----------------------------------------------------------- republish guard

sub test_republish_guard_dies_on_future {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    my $source = "$site->{ source_dir }/2030y01m01d_00h00m00s-future.md";
    _write_post( $source, 'Future Post', '2030-01-01 00:00:00' );

    my $ok = eval { republish_source( $source, $config, $tt ); 1 };
    my $err = $@;
    ok( !$ok, 'republish_source refuses future-scheduled post' );
    like( "$err", qr/scheduled for future/,
        'republish error explains the deadline' );

    teardown_test_site( $site );
}

# ------------------------------------------------------------------- drafts

sub test_parse_draft_sentinel {
    my $post = _parse_via_file('draft');
    is( $post->{ publish_at }, 'draft', 'draft sentinel: plain string' );
    ok( !ref $post->{ publish_at }, 'draft sentinel: not a DateTime' );

    for my $input ( 'Draft', 'DRAFT', 'draft', '  draft  ' ) {
        my $parsed = _parse_via_file( $input );
        is( $parsed->{ publish_at }, 'draft',
            "draft sentinel: case/whitespace variant: '$input'" );
    }
}

sub test_parse_future_keyword_dies {
    for my $input ( 'future', 'never', 'pending' ) {
        my $post = eval { _parse_via_file( $input ) };
        my $err  = $@;
        ok( !$post && $err, "dies on keyword: $input" );
        like( "$err", qr/Invalid publish_at/,
            "error mentions publish_at: $input" );
    }
}

sub test_draft_not_published {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    _write_post(
        "$site->{ source_dir }/2026y12m23d_09h00m00s-draft.md",
        'Draft Post', 'draft'
    );

    my $result =
        incremental_publish_posts( $config, $tt, $site->{ source_dir } );
    is( scalar @$result, 0, 'draft: nothing published' );
    ok( !-e "$site->{ publication_dir }/2026y12m23d_09h00m00s-draft.html",
        'draft: no html written' );
    ok(
        !-e _meta_path( $site, '2026y12m23d_09h00m00s-draft.html' ),
        'draft: no meta written'
    );

    teardown_test_site( $site );
}

sub test_force_does_not_publish_draft {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    _write_post(
        "$site->{ source_dir }/2026y12m23d_09h00m00s-draft.md",
        'Draft Post', 'draft'
    );

    my $result =
        incremental_publish_posts( $config, $tt, $site->{ source_dir }, 1 );
    is( scalar @$result, 0, '--force does not publish a draft' );

    teardown_test_site( $site );
}

sub test_undraft_publishes {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    my $source = "$site->{ source_dir }/2020y01m01d_00h00m00s-draft.md";
    _write_post( $source, 'Draft Post', 'draft' );

    my $first =
        incremental_publish_posts( $config, $tt, $site->{ source_dir } );
    is( scalar @$first, 0, 'drafted: nothing published' );
    ok(
        !-e "$site->{ publication_dir }/2020y01m01d_00h00m00s-draft.html",
        'drafted: no html written'
    );

    _write_post( $source, 'Draft Post', '2020-01-01 00:00:00' );

    my $second =
        incremental_publish_posts( $config, $tt, $site->{ source_dir } );
    is( scalar @$second, 1, 'un-drafted: post published' );
    ok(
        -e "$site->{ publication_dir }/2020y01m01d_00h00m00s-draft.html",
        'un-drafted: html exists'
    );
    ok(
        -e _meta_path( $site, '2020y01m01d_00h00m00s-draft.html' ),
        'un-drafted: meta exists'
    );

    teardown_test_site( $site );
}

sub test_draft_excluded_from_front_page {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    _write_post(
        "$site->{ source_dir }/2020y01m01d_00h00m00s-past.md",
        'Past Post', '2020-01-01 00:00:00'
    );
    _write_post(
        "$site->{ source_dir }/2026y12m23d_09h00m00s-draft.md",
        'Draft Post', 'draft'
    );

    incremental_publish_posts( $config, $tt, $site->{ source_dir } );

    my $all = read_all_meta( $config, 'post' );
    is( scalar @$all, 1, 'aggregate source: only the past post has meta' );
    is( $all->[ 0 ]{ title }, 'Past Post',
        'aggregate source: the draft is absent' );

    fill_body_for_top_n( $all, $site->{ publication_dir }, 5 );
    publish_front_page( $config, $tt, $all );

    open my $fh, '<', "$site->{ publication_dir }/blog.html"
        or die "Cannot read blog.html: $!";
    local $/;
    my $html = <$fh>;
    close $fh;

    like( $html, qr/Past Post/, 'front page includes the past post' );
    unlike( $html, qr/Draft Post/,
        'front page excludes the draft post' );

    teardown_test_site( $site );
}

sub test_republish_guard_dies_on_draft {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    my $source = "$site->{ source_dir }/2026y12m23d_09h00m00s-draft.md";
    _write_post( $source, 'Draft Post', 'draft' );

    my $ok = eval { republish_source( $source, $config, $tt ); 1 };
    my $err = $@;
    ok( !$ok, 'republish_source refuses a draft' );
    like( "$err", qr/marked as a draft/,
        'republish error explains the draft' );

    teardown_test_site( $site );
}