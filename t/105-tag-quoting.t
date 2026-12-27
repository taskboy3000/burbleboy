use Modern::Perl '2018';

use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";

use Test2::V0;
use Template;
use TestHelper qw(setup_test_site teardown_test_site test_config);

use Burbleboy::Model::Post qw(parse_post);
use Burbleboy::Publish qw(publish_post publish_tags_index read_all_meta);

Main();
exit;

sub Main {
    test_quoted_tags_are_stripped();
    test_single_quoted_tags();
    test_unbalanced_quotes_kept();
    test_empty_quoted_tag_dropped();
    test_unquoted_tags_regression();
    test_tags_page_anchor_encoding();
    test_hash_bucket_for_non_letters();
    test_note_hashtag_links_still_match();
    done_testing();
}

sub _write_source {
    my ( $site, $name, $content ) = @_;
    my $file = "$site->{ source_dir }/$name";
    open my $fh, '>', $file or die "Cannot write $file: $!";
    print $fh $content;
    close $fh;
    return $file;
}

sub _parse_tags_of {
    my ( $site, $name, $content ) = @_;
    my $file = _write_source( $site, $name, $content );
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    my $post = parse_post( $file, $config );
    return $post->{ tags };
}

sub test_quoted_tags_are_stripped {
    my $site = setup_test_site();
    my $tags = _parse_tags_of(
        $site,
        'quoted.md',
        "title: The Smaller Web\ntags: \"indie web\", \"web 1.0\"\n\nBody.\n"
    );

    is( ref $tags, 'ARRAY', 'double-quoted tags parse to arrayref' );
    is(
        [ sort @$tags ],
        [ 'indie web', 'web 1.0' ],
        'surrounding double quotes are stripped, inner content kept'
    );

    teardown_test_site( $site );
}

sub test_single_quoted_tags {
    my $site = setup_test_site();
    my $tags = _parse_tags_of(
        $site,
        'single.md',
        "title: Mixed\ntags: 'web 1.0', perl\n\nBody.\n"
    );

    is(
        [ sort @$tags ],
        [ 'perl', 'web 1.0' ],
        'single-quoted tags lose their quotes too'
    );

    teardown_test_site( $site );
}

sub test_unbalanced_quotes_kept {
    my $site = setup_test_site();
    my $tags = _parse_tags_of(
        $site,
        'unbalanced.md',
        "title: Odd\ntags: \"foo, bar\n\nBody.\n"
    );

    is(
        [ sort @$tags ],
        [ '"foo', 'bar' ],
        'unbalanced quote is left in the tag, not silently eaten'
    );

    teardown_test_site( $site );
}

sub test_empty_quoted_tag_dropped {
    my $site = setup_test_site();
    my $tags = _parse_tags_of(
        $site,
        'emptyq.md',
        "title: Empty\ntags: \"\", perl\n\nBody.\n"
    );

    is( [@$tags], ['perl'], 'empty quoted tag is dropped' );

    teardown_test_site( $site );
}

sub test_unquoted_tags_regression {
    my $site = setup_test_site();
    my $tags = _parse_tags_of(
        $site,
        'plain.md',
        "title: Plain\ntags: perl, blogging\n\nBody.\n"
    );

    is(
        [ sort @$tags ],
        [ 'blogging', 'perl' ],
        'plain comma-separated tags still parse'
    );

    teardown_test_site( $site );
}

sub _real_tt {
    my $tt = Template->new(
        {   INCLUDE_PATH => "$FindBin::Bin/../lib/Burbleboy/Template",
            ENCODING     => 'utf8',
        }
    );
    return $tt;
}

sub test_tags_page_anchor_encoding {
    my $site = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };

    my $tt = _real_tt();

    my $file = _write_source(
        $site,
        '2026y12m27d_17h08m34s-the-smaller-web.md',
        "title: The Smaller Web\ntags: \"indie web\", \"web 1.0\"\n\nBody.\n"
    );
    publish_post( $file, $config, $tt );

    my $results = read_all_meta( $config );
    my $post    = $results->[ 0 ];
    my ( $tag )
        = grep { $_->{ name } eq 'indie web' } @{ $post->{ tags } };

    ok $tag, 'meta round-trip keeps the unquoted tag name';
    like $tag->{ uri },
        qr{/tags\.html#tag-indie%2520web-list$},
        'tag uri double-encodes the space so the browser decode lands on the id';

    publish_tags_index( $config, $tt, $results );

    open my $fh, '<', "$site->{ publication_dir }/tags.html" or die;
    my $content = do { local $/; <$fh> };
    close $fh;

    like $content,
        qr/id="tag-indie%20web-list"/,
        'tags page anchor id matches the encoded tag uri';
    unlike $content,
        qr/"indie web"/,
        'no literal quoted tag names remain on the tags page';
    like $content,
        qr{<h4>indie web \(1\)</h4>},
        'tag displays without quotes';

    # the tag must be filed under I, not Z
    my ( $i_section ) =
        $content =~ m{<li id="I-tag-list">(.*?)<li id="J-tag-list">}s;
    ok $i_section && $i_section =~ /indie web/,
        'indie web is grouped under I';
    my ( $z_section ) =
        $content =~ m{<li id="Z-tag-list">(.*?)</ul>\s*</li>\s*</ul>}s;
    ok !$z_section || $z_section !~ /indie web/,
        'indie web no longer hides in the Z bucket';

    teardown_test_site( $site );
}

sub test_hash_bucket_for_non_letters {
    my $site = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };

    my $tt = _real_tt();

    my $posts = [
        {   title => 'Numeric Tag Post',
            uri   => '/numeric.html',
            tags  => [ '1-31' ],
        },
    ];

    publish_tags_index( $config, $tt, $posts );

    open my $fh, '<', "$site->{ publication_dir }/tags.html" or die;
    my $content = do { local $/; <$fh> };
    close $fh;

    like $content,
        qr/id="#-tag-list"/,
        'tags page has a bucket section for non-letter-first tags';
    like $content,
        qr/href="#%23-tag-list"/,
        'index nav links to the hash bucket with a valid fragment';

    # the '#' bucket renders after Z, so it runs to the end of the list
    my $pos = index( $content, 'id="#-tag-list"' );
    ok $pos >= 0, 'hash bucket section exists';
    my $tail = substr( $content, $pos );
    like $tail, qr/1-31/,
        'numeric-first tag is grouped in the hash bucket';

    my ( $z_section ) =
        $content =~ m{<li id="Z-tag-list">(.*?)<li id="#-tag-list">}s;
    ok $z_section && $z_section !~ /1-31/,
        'numeric-first tag no longer hides in the Z bucket';

    teardown_test_site( $site );
}

sub test_note_hashtag_links_still_match {
    my $site = setup_test_site();
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };

    my $tt = _real_tt();

    # Note.pm hashtags are [a-z0-9-]+ plus underscores; the anchor
    # encoder must leave those untouched so note links keep matching.
    my $notes = [
        {   title     => undef,
            body_html => '<a href="tags.html#tag-foo_bar-list">#foo_bar</a>',
            body      => '#foo_bar',
            date      => 1717344000,
            uri       => '/notes/foo.html',
            tags      => [ 'foo_bar' ],
        },
    ];

    publish_tags_index( $config, $tt, [], $notes );

    open my $fh, '<', "$site->{ publication_dir }/tags.html" or die;
    my $content = do { local $/; <$fh> };
    close $fh;

    like $content,
        qr/id="tag-foo_bar-list"/,
        'underscore tag anchor id is unencoded, matching Note.pm links';

    teardown_test_site( $site );
}