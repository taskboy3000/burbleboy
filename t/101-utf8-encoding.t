use Modern::Perl '2018';

use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";

use Test2::V0;
use File::Temp qw(tempdir);
use Template;
use JSON;
use utf8;
use TestHelper qw(setup_test_site teardown_test_site test_config);

use Burbleboy::Publish qw(
    publish_post publish_note
    write_meta read_all_meta
    extract_body_from_html fill_body_for_posts fill_body_for_top_n
    publish_front_page publish_archive_page
    publish_atom_feed publish_json_feed
    publish_notes_roll publish_notes_json
);

# ---------------------------------------------------------------------------
# UTF-8 coverage for the full pipeline: source parsing, meta round-trip,
# body re-extraction from published HTML, aggregate pages, and feeds.
# Single-item publish paths are covered by 060/061 (emoji tests); this file
# covers the incremental/meta round-trip where bodies are read back from
# disk and re-rendered into aggregates and feeds.
# ---------------------------------------------------------------------------

# UTF-8 test strings: Latin-1 supplement, em dash, CJK, emoji.
our ( $UTF8_TITLE, $UTF8_BODY );
$UTF8_TITLE = 'Café über die Straße — 日本語のタイトル 🚀';
$UTF8_BODY  = 'Grüße aus München! Ça parle français, 日本語も話せます。';

Main();
exit;

sub _write_minimal_templates {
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

    open $fh, '>', "$dir/note.tt" or die "Cannot write note.tt: $!";
    print $fh <<'EOF';
[% WRAPPER layout.tt %]
<div class="note">
<!-- POST_BODY_START -->
<div class="e-content">[% note.body_html %]</div>
<!-- POST_BODY_END -->
</div>
[% END %]
EOF
    close $fh;

    open $fh, '>', "$dir/front_page.tt"
        or die "Cannot write front_page.tt: $!";
    print $fh <<'EOF';
[% WRAPPER layout.tt %]
[% IF posts.size > 0 %]
[% FOREACH p = posts %]
<div class="post">[% p.title %]</div>
<div class="body">[% p.body %]</div>
[% END %]
[% ELSE %]
<p class="no-posts">No posts</p>
[% END %]
[% END %]
EOF
    close $fh;

    open $fh, '>', "$dir/archive.tt" or die "Cannot write archive.tt: $!";
    print $fh <<'EOF';
[% WRAPPER layout.tt %]
[% IF posts.size > 0 %]
[% FOREACH p = posts %]
<div class="archive-entry">[% p.year %]/[% p.month %] - [% p.title %]</div>
[% END %]
[% ELSE %]
<p class="no-posts">No archive posts</p>
[% END %]
[% END %]
EOF
    close $fh;

    open $fh, '>', "$dir/tags.tt" or die "Cannot write tags.tt: $!";
    print $fh <<'EOF';
[% WRAPPER layout.tt %]
[% IF tag_links.size == 0 %]<p class="no-tags">No tags</p>[% END %]
[% END %]
EOF
    close $fh;

    open $fh, '>', "$dir/feed.tt" or die "Cannot write feed.tt: $!";
    print $fh <<'EOF';
<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>[% config.title %]</title>
[% FOR post IN posts %]
  <entry>
    <title>[% post.title %]</title>
    <link href="[% post.uri %]"/>
    <content type="html">[% post.body %]</content>
  </entry>
[% END %]
</feed>
EOF
    close $fh;

    open $fh, '>', "$dir/notes_roll.tt"
        or die "Cannot write notes_roll.tt: $!";
    print $fh <<'EOF';
[% IF notes.size > 0 %]
[% FOREACH note = notes %]
<div class="note">
  <div class="body">[% note.body_html %]</div>
</div>
[% END %]
[% ELSE %]
<em>No notes posted yet.</em>
[% END %]
EOF
    close $fh;
}

sub _slurp_utf8 {
    my ( $file ) = @_;
    open my $fh, '<:encoding(UTF-8)', $file or die "Cannot read $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;
    return $content;
}

sub _slurp_raw {
    my ( $file ) = @_;
    open my $fh, '<:raw', $file or die "Cannot read $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;
    return $content;
}

# --- Meta round-trip with UTF-8 titles/tags -------------------------------

sub test_write_read_meta_utf8 {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };

    my $item = {
        published_filename => 'utf8-post.html',
        title              => $UTF8_TITLE,
        date               => '2024-06-15T12:00:00',
        uri                => 'http://example.com/utf8-post.html',
        tags               => [ 'café', '日本語' ],
        reading_time       => 3,
        id                 => 'abc123',
        description        => '',
        source_file        => '/tmp/utf8-post.md',
    };

    write_meta( $item, $config, 'post' );

    my $meta_file =
        $site->{ publication_dir } . '/_burbleboy/utf8-post.html.meta.json';
    ok( -e $meta_file, 'meta file written for UTF-8 post' );

    # read_all_meta skips entries whose published HTML is missing.
    open my $html_fh, '>', "$site->{ publication_dir }/utf8-post.html"
        or die "Cannot write dummy html: $!";
    print $html_fh '<html><body>dummy</body></html>';
    close $html_fh;

    my $all = read_all_meta( $config, 'post' );
    is( scalar @$all, 1, 'read_all_meta returns one post' );
    is( $all->[ 0 ]{ title }, $UTF8_TITLE,
        'meta round-trip preserves UTF-8 title' );

    is( ref $all->[ 0 ]{ tags }, 'ARRAY', 'tags is an arrayref' );
    my @tag_names = map { $_->{ name } } @{ $all->[ 0 ]{ tags } };
    ok( ( grep { $_ eq 'café' } @tag_names ),
        'meta round-trip preserves UTF-8 tag (café)' );
    ok( ( grep { $_ eq '日本語' } @tag_names ),
        'meta round-trip preserves UTF-8 tag (日本語)' );

    teardown_test_site( $site );
}

# --- Body extraction returns proper character strings ---------------------

sub test_extract_body_utf8 {
    my $dir  = tempdir( CLEANUP => 1 );
    my $file = "$dir/utf8.html";
    open my $fh, '>:encoding(UTF-8)', $file or die "Cannot write $file: $!";
    print $fh
"<html><!-- POST_BODY_START --><p>$UTF8_BODY</p><!-- POST_BODY_END --></html>";
    close $fh;

    my $body = extract_body_from_html( $file );
    ok( defined $body, 'extract_body_from_html returns defined body' );
    is( $body, "<p>$UTF8_BODY</p>",
        'extract_body_from_html returns exact UTF-8 body' );
    ok( utf8::is_utf8($body),
        'extracted body has UTF8 flag set (character string, not octets)' );
}

sub test_fill_body_utf8 {
    my $dir = tempdir( CLEANUP => 1 );
    my $file = "$dir/fill-utf8.html";
    open my $fh, '>:encoding(UTF-8)', $file or die "Cannot write $file: $!";
    print $fh
"<html><!-- POST_BODY_START --><p>$UTF8_BODY</p><!-- POST_BODY_END --></html>";
    close $fh;

    my $posts = [
        {   published_filename => 'fill-utf8.html',
            body_html          => '',
            body               => ''
        }
    ];
    fill_body_for_posts( $posts, $dir );

    is( $posts->[ 0 ]{ body_html }, "<p>$UTF8_BODY</p>",
        'fill_body_for_posts fills UTF-8 body_html' );
    is( $posts->[ 0 ]{ body }, "<p>$UTF8_BODY</p>",
        'fill_body_for_posts fills UTF-8 body' );
    ok( utf8::is_utf8( $posts->[ 0 ]{ body_html } ),
        'filled body_html has UTF8 flag set' );
}

# --- End-to-end: published post with UTF-8 survives aggregate rebuild -----

sub test_aggregates_utf8_end_to_end {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    $config->{ title }            = 'Test Site';
    $config->{ author_name }      = 'Test Author';
    $config->{ author_email }     = 'author@example.com';
    $config->{ show_max_posts }   = 5;

    _write_minimal_templates( $site->{ tmpdir } );

    my $tt = Template->new(
        {   INCLUDE_PATH => $site->{ tmpdir },
            ABSOLUTE     => 1,
            RELATIVE     => 1,
        }
    );

    my $source = "$site->{ source_dir }/2024y06m15d_12h00m00s-utf8.md";
    open my $fh, '>:encoding(UTF-8)', $source
        or die "Cannot write $source: $!";
    print $fh "title: $UTF8_TITLE\ntags: café\n\n$UTF8_BODY\n";
    close $fh;

    my $warnings = '';
    local $SIG{ __WARN__ } = sub { $warnings .= shift };

    my $post = publish_post( $source, $config, $tt );
    is( $warnings, '', 'no warnings during UTF-8 publish_post' );

    # Single post page must contain the UTF-8 text.
    my $post_html = _slurp_utf8( $post->{ publication_file } );
    like( $post_html, qr/\Q$UTF8_TITLE\E/,
        'published post page contains UTF-8 title' );
    like( $post_html, qr/\Q$UTF8_BODY\E/,
        'published post page contains UTF-8 body' );

    # Rebuild aggregates from meta (the incremental path): bodies are
    # re-read from the published HTML files.
    my $all_posts = read_all_meta( $config, 'post' );
    is( $all_posts->[ 0 ]{ title }, $UTF8_TITLE,
        'read_all_meta preserves UTF-8 title for aggregates' );
    fill_body_for_top_n( $all_posts, $site->{ publication_dir }, 5 );
    fill_body_for_posts( $all_posts, $site->{ publication_dir } );

    publish_front_page( $config, $tt, $all_posts );
    publish_archive_page( $config, $tt, $all_posts );
    publish_atom_feed( $config, $tt, $all_posts );
    publish_json_feed( $config, $tt, $all_posts );

    is( $warnings, '', 'no warnings during UTF-8 aggregate rebuild' );

    my $blog = _slurp_utf8( "$site->{ publication_dir }/blog.html" );
    like( $blog, qr/\Q$UTF8_TITLE\E/,
        'front page contains UTF-8 title from meta' );
    like( $blog, qr/\Q$UTF8_BODY\E/,
        'front page contains UTF-8 body re-extracted from HTML' );

    my $archive = _slurp_utf8( "$site->{ publication_dir }/archive.html" );
    like( $archive, qr/\Q$UTF8_TITLE\E/,
        'archive page contains UTF-8 title' );

    my $atom = _slurp_utf8( "$site->{ publication_dir }/atom.xml" );
    like( $atom, qr/\Q$UTF8_TITLE\E/,
        'atom feed contains UTF-8 title' );
    like( $atom, qr/\Q$UTF8_BODY\E/,
        'atom feed contains UTF-8 body' );

    my $json_raw = _slurp_raw( "$site->{ publication_dir }/feed.json" );
    my $feed     = JSON::decode_json( $json_raw );
    is( $feed->{ items }[ 0 ]{ title }, $UTF8_TITLE,
        'JSON feed contains UTF-8 title' );
    like( $feed->{ items }[ 0 ]{ content_html }, qr/\Q$UTF8_BODY\E/,
        'JSON feed contains UTF-8 body' );

    teardown_test_site( $site );
}

# --- End-to-end: note with UTF-8 survives notes roll + JSON feed ----------

sub test_notes_utf8_end_to_end {
    my $site   = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    $config->{ title }            = 'Test Site';
    $config->{ author_name }      = 'Test Author';
    $config->{ show_max_posts }   = 5;

    _write_minimal_templates( $site->{ tmpdir } );

    my $tt = Template->new(
        {   INCLUDE_PATH => $site->{ tmpdir },
            ABSOLUTE     => 1,
            RELATIVE     => 1,
        }
    );

    my $source = "$site->{ source_dir }/utf8-note.txt";
    open my $fh, '>:encoding(UTF-8)', $source
        or die "Cannot write $source: $!";
    print $fh "Notiz über die Straße — 日本語のノート 🚀\n";
    close $fh;

    my $warnings = '';
    local $SIG{ __WARN__ } = sub { $warnings .= shift };

    my $note = publish_note( $source, $config, $tt );
    is( $warnings, '', 'no warnings during UTF-8 publish_note' );

    my $note_html = _slurp_utf8( $note->{ publication_file } );
    like( $note_html, qr/Notiz über die Straße/,
        'published note page contains UTF-8 text' );
    like( $note_html, qr/日本語のノート/,
        'published note page contains CJK text' );

    my $all_notes = read_all_meta( $config, 'note' );
    is( scalar @$all_notes, 1, 'read_all_meta returns one note' );

    fill_body_for_posts( $all_notes, $site->{ publication_dir } );

    is( $warnings, '', 'no warnings filling UTF-8 note bodies' );

    publish_notes_roll( $config, $tt, $all_notes );
    publish_notes_json( $config, $tt, $all_notes );

    my $roll = _slurp_utf8( "$site->{ publication_dir }/notes_roll.html" );
    like( $roll, qr/Notiz über die Straße/,
        'notes roll contains UTF-8 note body' );
    like( $roll, qr/日本語のノート/,
        'notes roll contains CJK note body' );

    my $json_raw = _slurp_raw(
        "$site->{ publication_dir }/recent_notes.json" );
    my $feed = JSON::decode_json( $json_raw );
    like( $feed->{ items }[ 0 ]{ content_html },
        qr/Notiz über die Straße/,
        'notes JSON feed contains UTF-8 note body' );
    like( $feed->{ items }[ 0 ]{ content_html }, qr/日本語のノート/,
        'notes JSON feed contains CJK note body' );

    teardown_test_site( $site );
}

sub Main {
    test_write_read_meta_utf8();
    test_extract_body_utf8();
    test_fill_body_utf8();
    test_aggregates_utf8_end_to_end();
    test_notes_utf8_end_to_end();
    done_testing();
}