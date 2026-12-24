use Modern::Perl '2018';

use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";

use Test2::V0;
use Template;
use TestHelper qw(setup_test_site teardown_test_site test_config);

use Burbleboy::Publish qw(
    unpublish_source incremental_publish_posts incremental_publish_notes
    read_all_meta publish_front_page fill_body_for_top_n prune_orphans
);

Main();
exit;

# ---------------------------------------------------------------- helpers

sub _write_templates {
    my ( $dir ) = @_;

    open my $fh, '>', "$dir/layout.tt" or die "Cannot write layout.tt: $!";
    print $fh <<'EOF';
<!DOCTYPE html>
<html>
<head><title>[% config.title %]</title></head>
<body>[% content %]</body>
</html>
EOF
    close $fh;

    open $fh, '>', "$dir/note.tt" or die "Cannot write note.tt: $!";
    print $fh <<'EOF';
[% WRAPPER 'layout.tt' %]
<div class="note"><!-- POST_BODY_START --><div class="e-content">[% note.body %]</div><!-- POST_BODY_END --></div>
[% END %]
EOF
    close $fh;

    open $fh, '>', "$dir/single_post.tt"
        or die "Cannot write single_post.tt: $!";
    print $fh <<'EOF';
[% WRAPPER layout.tt %]
<article>
<h1>[% post.title %]</h1>
<!-- POST_BODY_START -->
<div class="body e-content">[% post.body %]</div>
<!-- POST_BODY_END -->
</article>
[% END %]
EOF
    close $fh;

    open $fh, '>', "$dir/front_page.tt"
        or die "Cannot write front_page.tt: $!";
    print $fh <<'EOF';
[% WRAPPER layout.tt %]
[% FOREACH p = posts %]
<div class="post">[% p.title %]</div>
<div class="body">[% p.body %]</div>
[% END %]
[% END %]
EOF
    close $fh;

    open $fh, '>', "$dir/archive.tt" or die "Cannot write archive.tt: $!";
    print $fh <<'EOF';
[% WRAPPER layout.tt %]
[% FOREACH p = posts %]
<div class="archive-entry">[% p.year %]/[% p.month %] - [% p.title %]</div>
[% END %]
[% END %]
EOF
    close $fh;

    open $fh, '>', "$dir/tags.tt" or die "Cannot write tags.tt: $!";
    print $fh <<'EOF';
[% WRAPPER layout.tt %]
[% FOREACH letter = ['A'..'Z'] %]
[% IF tag_links.$letter %]
[% FOREACH tag = tag_links.$letter.keys.sort %]
[% FOREACH link = tag_links.$letter.$tag %]
<a href="[% link.uri %]" class="tag-link">[% link.title %]</a>
[% END %]
[% END %]
[% END %]
[% END %]
[% END %]
EOF
    close $fh;

    open $fh, '>', "$dir/notes_roll.tt"
        or die "Cannot write notes_roll.tt: $!";
    print $fh <<'EOF';
[% WRAPPER layout.tt %]
[% FOREACH note = notes %]
<div class="note">[% note.body %]</div>
[% END %]
[% END %]
EOF
    close $fh;

    open $fh, '>', "$dir/feed.tt" or die "Cannot write feed.tt: $!";
    print $fh <<'EOF';
<?xml version="1.0"?>
<feed xmlns="http://www.w3.org/2005/Atom">
[% FOR post IN posts %]
<entry><title>[% post.title %]</title></entry>
[% END %]
</feed>
EOF
    close $fh;
}

sub _make_tt {
    my ( $dir ) = @_;
    return Template->new(
        {   INCLUDE_PATH => $dir,
            ABSOLUTE     => 1,
            RELATIVE     => 1,
        }
    );
}

sub _setup_site {
    my ( $site ) = @_;

    my $config = test_config();
    $config->{ source_directory }      = $site->{ source_dir };
    $config->{ publication_path }      = $site->{ publication_dir };
    $config->{ publication_directory } = $site->{ publication_dir };
    $config->{ author_name }           = 'Test Author';

    _write_templates( $site->{ tmpdir } );
    my $tt = _make_tt( $site->{ tmpdir } );

    return ( $config, $tt );
}

sub _slurp {
    my ( $file ) = @_;
    open my $fh, '<', $file or die "Cannot read $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;
    return $content;
}

sub _write_post {
    my ( $path, $title ) = @_;
    open my $fh, '>', $path or die "Cannot write $path: $!";
    print $fh "title: $title\n\nBody of $title.\n";
    close $fh;
}

sub _meta_path {
    my ( $site, $published_filename ) = @_;
    return "$site->{ publication_dir }/_burbleboy/$published_filename.meta.json";
}

# ------------------------------------------------------------------- tests

sub test_post_unpublish_happy_path {
    my $site   = setup_test_site();
    my ( $config, $tt ) = _setup_site( $site );

    my $source = "$site->{ source_dir }/2024y01m15d_12h00m00s-gone-post.md";
    _write_post( $source, 'Gone Post' );
    my $source_content = _slurp( $source );

    my $published =
        incremental_publish_posts( $config, $tt, $site->{ source_dir }, 0, 0,
            0 );
    is( scalar @$published, 1, 'one post published' );

    my $post      = $published->[ 0 ];
    my $pub_file  = $post->{ publication_file };
    my $meta_file = _meta_path( $site, $post->{ published_filename } );

    ok( -e $pub_file,  'published post HTML exists before unpublish' );
    ok( -e $meta_file, 'meta file exists before unpublish' );

    my $rc = unpublish_source( $source, $config, $tt, { verbose => 1 } );
    is( $rc, 1, 'unpublish_source returns 1' );

    ok( !-e $pub_file,  'published HTML removed' );
    ok( !-e $meta_file, 'meta file removed' );
    ok( !-e $source,    'source file removed from source dir' );

    my $dest =
          "$site->{ source_dir }/_unpublished/"
        . "2024y01m15d_12h00m00s-gone-post.md";
    ok( -e $dest, 'source moved to _unpublished/' );
    is( _slurp( $dest ), $source_content,
        'moved source content is byte-identical' );

    teardown_test_site( $site );
}

sub test_aggregates_updated {
    my $site   = setup_test_site();
    my ( $config, $tt ) = _setup_site( $site );

    my $source = "$site->{ source_dir }/2024y01m15d_12h00m00s-gone-post.md";
    _write_post( $source, 'Gone Post' );

    incremental_publish_posts( $config, $tt, $site->{ source_dir }, 0, 0, 0 );

    my $posts = read_all_meta( $config, 'post' );
    fill_body_for_top_n( $posts, $site->{ publication_dir }, 5 );
    publish_front_page( $config, $tt, $posts );

    like( _slurp( "$site->{ publication_dir }/blog.html" ),
        qr/Gone Post/, 'front page shows the post before unpublish' );

    unpublish_source( $source, $config, $tt, {} );

    my $after = read_all_meta( $config, 'post' );
    ok(
        !grep( { $_->{ title } eq 'Gone Post' } @$after ),
        'no meta entry for the unpublished post remains'
    );

    fill_body_for_top_n( $after, $site->{ publication_dir }, 5 );
    publish_front_page( $config, $tt, $after );

    unlike( _slurp( "$site->{ publication_dir }/blog.html" ),
        qr/Gone Post/, 'front page no longer shows the unpublished post' );

    teardown_test_site( $site );
}

sub test_note_unpublish_happy_path {
    my $site   = setup_test_site();
    my ( $config, $tt ) = _setup_site( $site );

    my $notes_dir = "$site->{ source_dir }/notes";
    mkdir $notes_dir or die "Cannot create $notes_dir: $!";

    my $note_source = "$notes_dir/2024y01m15d_13h00m00s-test-note.txt";
    open my $fh, '>', $note_source or die "Cannot write $note_source: $!";
    print $fh "A test note body.\n";
    close $fh;
    my $note_content = _slurp( $note_source );

    my $published =
        incremental_publish_notes( $config, $tt, $notes_dir, 0, 0, 0 );
    is( scalar @$published, 1, 'one note published' );

    my $note      = $published->[ 0 ];
    my $pub_file  = $note->{ publication_file };
    my $meta_file =
        _meta_path( $site, $note->{ published_filename } );

    ok( -e $pub_file,  'published note HTML exists before unpublish' );
    ok( -e $meta_file, 'note meta file exists before unpublish' );

    my $rc = unpublish_source( $note_source, $config, $tt, {} );
    is( $rc, 1, 'unpublish_source returns 1 for a note' );

    ok( !-e $pub_file,     'published note HTML removed' );
    ok( !-e $meta_file,    'note meta file removed' );
    ok( !-e $note_source,  'note source removed from notes dir' );

    my $dest =
          "$site->{ source_dir }/_unpublished/"
        . "2024y01m15d_13h00m00s-test-note.txt";
    ok( -e $dest, 'note source moved to _unpublished/' );
    is( _slurp( $dest ), $note_content,
        'moved note content is byte-identical' );

    teardown_test_site( $site );
}

sub test_unpublished_dir_not_scanned {
    my $site   = setup_test_site();
    my ( $config, $tt ) = _setup_site( $site );

    my $source = "$site->{ source_dir }/2024y01m15d_12h00m00s-gone-post.md";
    _write_post( $source, 'Gone Post' );

    incremental_publish_posts( $config, $tt, $site->{ source_dir }, 0, 0, 0 );

    unpublish_source( $source, $config, $tt, {} );

    my $republished =
        incremental_publish_posts( $config, $tt, $site->{ source_dir }, 0, 0,
            0 );
    is( scalar @$republished, 0,
        '_unpublished/ is not scanned for posts on the next publish run' );

    ok(
        -e "$site->{ source_dir }/_unpublished/2024y01m15d_12h00m00s-gone-post.md",
        'source still sitting in _unpublished/'
    );
    ok( !-e $source,
        'source not resurrected into the source dir' );

    teardown_test_site( $site );
}

sub test_restore_lifecycle {
    my $site   = setup_test_site();
    my ( $config, $tt ) = _setup_site( $site );

    my $base = '2024y01m15d_12h00m00s-gone-post.md';
    my $source = "$site->{ source_dir }/$base";
    _write_post( $source, 'Gone Post' );

    my $published =
        incremental_publish_posts( $config, $tt, $site->{ source_dir }, 0, 0,
            0 );
    is( scalar @$published, 1, 'post published initially' );
    my $post = $published->[ 0 ];

    unpublish_source( $source, $config, $tt, {} );

    my $dest = "$site->{ source_dir }/_unpublished/$base";
    ok( rename( $dest, $source ), 'moved source back into source dir' );

    my $republished =
        incremental_publish_posts( $config, $tt, $site->{ source_dir }, 0, 0,
            0 );
    is( scalar @$republished, 1, 'restored source republished' );

    ok( -e $post->{ publication_file }, 'published HTML exists again' );
    ok( -e _meta_path( $site, $post->{ published_filename } ),
        'meta file exists again' );

    my $all = read_all_meta( $config, 'post' );
    ok(
        grep( { $_->{ title } eq 'Gone Post' } @$all ),
        'restored post appears in read_all_meta'
    );

    teardown_test_site( $site );
}

sub test_dryrun_changes_nothing {
    my $site   = setup_test_site();
    my ( $config, $tt ) = _setup_site( $site );

    my $source = "$site->{ source_dir }/2024y01m15d_12h00m00s-gone-post.md";
    _write_post( $source, 'Gone Post' );
    my $source_content = _slurp( $source );

    my $published =
        incremental_publish_posts( $config, $tt, $site->{ source_dir }, 0, 0,
            0 );
    my $post      = $published->[ 0 ];
    my $pub_file  = $post->{ publication_file };
    my $meta_file = _meta_path( $site, $post->{ published_filename } );
    my $html_content = _slurp( $pub_file );

    my $rc = unpublish_source( $source, $config, $tt,
        { dryrun => 1, verbose => 1 } );
    is( $rc, 0, 'dryrun unpublish returns 0' );

    ok( -e $source, 'source still in place after dryrun' );
    is( _slurp( $source ), $source_content,
        'source content unchanged after dryrun' );
    ok( -e $pub_file,  'published HTML still in place after dryrun' );
    is( _slurp( $pub_file ), $html_content,
        'published HTML unchanged after dryrun' );
    ok( -e $meta_file, 'meta file still in place after dryrun' );
    ok(
        !-d "$site->{ source_dir }/_unpublished",
        'no _unpublished/ dir created by dryrun'
    );

    teardown_test_site( $site );
}

sub test_never_published_source_still_moves {
    my $site   = setup_test_site();
    my ( $config, $tt ) = _setup_site( $site );

    my $source = "$site->{ source_dir }/2024y01m15d_12h00m00s-never-published.md";
    _write_post( $source, 'Never Published' );
    my $source_content = _slurp( $source );

    my $rc = eval { unpublish_source( $source, $config, $tt, {} ) };
    my $err = $@;
    ok( !$err, 'unpublish never published without dying: ' . ( $err || '' ) );
    is( $rc, 1, 'unpublish_source returns 1 for a never-published source' );

    ok( !-e $source, 'never-published source removed from source dir' );

    my $dest =
          "$site->{ source_dir }/_unpublished/"
        . "2024y01m15d_12h00m00s-never-published.md";
    ok( -e $dest, 'never-published source moved to _unpublished/' );
    is( _slurp( $dest ), $source_content,
        'moved content is byte-identical' );

    teardown_test_site( $site );
}

sub test_destination_collision_hoisted {
    my $site   = setup_test_site();
    my ( $config, $tt ) = _setup_site( $site );

    my $base   = '2024y01m15d_12h00m00s-gone-post.md';
    my $source = "$site->{ source_dir }/$base";
    _write_post( $source, 'Gone Post' );

    my $published =
        incremental_publish_posts( $config, $tt, $site->{ source_dir }, 0, 0,
            0 );
    is( scalar @$published, 1, 'post published before collision test' );
    my $post      = $published->[ 0 ];
    my $pub_file  = $post->{ publication_file };
    my $meta_file = _meta_path( $site, $post->{ published_filename } );

    my $unpub_dir = "$site->{ source_dir }/_unpublished";
    mkdir $unpub_dir or die "Cannot create $unpub_dir: $!";
    open my $fh, '>', "$unpub_dir/$base" or die "Cannot write collision file: $!";
    print $fh "pre-existing file\n";
    close $fh;

    my $ok = eval { unpublish_source( $source, $config, $tt, {} ); 1 };
    my $err = $@;
    ok( !$ok, 'unpublish dies on destination collision' );
    like( "$err", qr/already exists/,
        'collision error explains the existing destination' );

    ok( -e $pub_file,  'published HTML intact after collision' );
    ok( -e $meta_file, 'meta file intact after collision' );
    ok( -e $source,    'source untouched after collision' );

    teardown_test_site( $site );
}

sub test_multiple_metas_one_source {
    my $site   = setup_test_site();
    my ( $config, $tt ) = _setup_site( $site );

    my $source = "$site->{ source_dir }/2024y01m15d_12h00m00s-gone-post.md";
    _write_post( $source, 'Gone Post' );

    my $published =
        incremental_publish_posts( $config, $tt, $site->{ source_dir }, 0, 0,
            0 );
    is( scalar @$published, 1, 'post published' );
    my $post      = $published->[ 0 ];
    my $pub_file  = $post->{ publication_file };
    my $meta_file = _meta_path( $site, $post->{ published_filename } );

    # Rename-history case: a second meta + HTML for the same source.
    my $meta_dir = "$site->{ publication_dir }/_burbleboy";
    require JSON;

    my $fake_older = {
        type               => 'post',
        title              => 'Gone Post Older',
        date               => '2023-06-15T12:00:00',
        uri                => 'http://example.com/older-gone.html',
        tags               => [],
        reading_time       => 1,
        id                 => 'oldergone999',
        description        => 'older dup',
        published_filename => 'older-gone.html',
        source_file        => $source,
    };
    open my $fh, '>', "$meta_dir/older-gone.html.meta.json"
        or die "Cannot write fake older meta: $!";
    print $fh JSON::encode_json( $fake_older );
    close $fh;
    open $fh, '>', "$site->{ publication_dir }/older-gone.html"
        or die "Cannot write fake older HTML: $!";
    print $fh
        "<!-- POST_BODY_START --><div class=\"body e-content\"><p>Old</p></div><!-- POST_BODY_END -->";
    close $fh;

    my $rc = unpublish_source( $source, $config, $tt, {} );
    is( $rc, 1, 'unpublish succeeds with multiple metas for one source' );

    ok( !-e $meta_file,                            'real meta removed' );
    ok( !-e "$meta_dir/older-gone.html.meta.json", 'duplicate meta removed' );
    ok( !-e $pub_file,                             'real HTML removed' );
    ok( !-e "$site->{ publication_dir }/older-gone.html",
        'duplicate HTML removed' );
    ok( -e "$site->{ source_dir }/_unpublished/2024y01m15d_12h00m00s-gone-post.md",
        'source moved to _unpublished/' );

    teardown_test_site( $site );
}

sub test_prune_two_metas_one_orphan_source {
    my $site   = setup_test_site();
    my ( $config, $tt ) = _setup_site( $site );

    my $source = "$site->{ source_dir }/2024y01m15d_12h00m00s-orphan-post.md";
    _write_post( $source, 'Orphan Post' );

    my $published =
        incremental_publish_posts( $config, $tt, $site->{ source_dir }, 0, 0,
            0 );
    is( scalar @$published, 1, 'post published' );
    my $post      = $published->[ 0 ];
    my $pub_file  = $post->{ publication_file };
    my $meta_file = _meta_path( $site, $post->{ published_filename } );

    # Second meta + dummy HTML for the same source.
    my $meta_dir = "$site->{ publication_dir }/_burbleboy";
    require JSON;

    my $fake_older = {
        type               => 'post',
        title              => 'Orphan Post Older',
        date               => '2023-06-15T12:00:00',
        uri                => 'http://example.com/older-orphan.html',
        tags               => [],
        reading_time       => 1,
        id                 => 'olderorphan999',
        description        => 'older dup',
        published_filename => 'older-orphan.html',
        source_file        => $source,
    };
    open my $fh, '>', "$meta_dir/older-orphan.html.meta.json"
        or die "Cannot write fake older meta: $!";
    print $fh JSON::encode_json( $fake_older );
    close $fh;
    open $fh, '>', "$site->{ publication_dir }/older-orphan.html"
        or die "Cannot write fake older HTML: $!";
    print $fh
        "<!-- POST_BODY_START --><div class=\"body e-content\"><p>Old</p></div><!-- POST_BODY_END -->";
    close $fh;

    # Orphan the source: both metas should now prune together.
    unlink $source or die "Cannot remove source: $!";

    my $count = prune_orphans( $config, 0, 0 );
    is( $count, 2, 'prune_orphans prunes both metas for the orphaned source' );

    ok( !-e $meta_file,                        'real meta removed by prune' );
    ok( !-e "$meta_dir/older-orphan.html.meta.json",
        'duplicate meta removed by prune' );
    ok( !-e $pub_file,                         'real HTML removed by prune' );
    ok( !-e "$site->{ publication_dir }/older-orphan.html",
        'duplicate HTML removed by prune' );

    teardown_test_site( $site );
}

sub Main {
    test_post_unpublish_happy_path();
    test_aggregates_updated();
    test_note_unpublish_happy_path();
    test_unpublished_dir_not_scanned();
    test_restore_lifecycle();
    test_dryrun_changes_nothing();
    test_never_published_source_still_moves();
    test_destination_collision_hoisted();
    test_multiple_metas_one_source();
    test_prune_two_metas_one_orphan_source();
    done_testing();
}