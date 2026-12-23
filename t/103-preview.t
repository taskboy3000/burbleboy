use Modern::Perl '2018';

use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";

use Test2::V0;
use Template;
use TestHelper qw(setup_test_site teardown_test_site test_config);

use Burbleboy::Config qw(config_defaults);
use Burbleboy::Publish qw(render_source publish_post publish_note);

Main();
exit;

sub Main {
    test_preview_post_matches_publish();
    test_preview_note_matches_publish();
    test_preview_writes_nothing();
    test_preview_future_publish_at_renders();
    test_preview_invalid_publish_at_handling();
    test_preview_missing_file_dies();
    test_preview_unreadable_file_dies();
    done_testing();
}

# ---------------------------------------------------------------- helpers

sub _real_tt {
    return Template->new(
        {   INCLUDE_PATH => "$FindBin::Bin/../lib/Burbleboy/Template",
            ENCODING     => 'utf8',
            ABSOLUTE     => 1,
            RELATIVE     => 1,
        }
    );
}

sub _preview_config {
    my ( $site ) = @_;
    my $config = test_config();
    $config->{ publication_path } = $site->{ publication_dir };
    # production configs get source_directory via read_config's _path->_directory
    # mapping; _detect_source_kind() relies on it for the notes-dir heuristic.
    $config->{ source_directory } = $site->{ source_dir };
    # merge engine/config defaults the real templates rely on
    my $defaults = config_defaults();
    for my $key ( keys %$defaults ) {
        $config->{ $key } //= $defaults->{ $key };
    }
    return $config;
}

sub _slurp {
    my ( $path ) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or die "Cannot read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    return $text;
}

# ---------------------------------------------------------------- tests

sub test_preview_post_matches_publish {
    my $site   = setup_test_site();
    my $config = _preview_config( $site );
    my $tt     = _real_tt();

    my $source = "$site->{ source_dir }/2024y01m15d_12h00m00s-preview.md";
    open my $fh, '>', $source or die "Cannot write source: $!";
    print $fh "title: Preview Post\ntags: perl, testing\n\nBody text.\n";
    close $fh;

    my $post = publish_post( $source, $config, $tt );
    my $published = _slurp( $post->{ publication_file } );

    my ( $kind, $item, $html ) = render_source( $source, $config, $tt );

    is( $kind, 'post', 'preview: kind is post' );
    is( $html, $published,
        'preview: rendered HTML identical to published HTML' );
    is( $item->{ title }, 'Preview Post', 'preview: item carries title' );
    is( scalar @{ $item->{ tags } }, 2, 'preview: tags expanded' );
    is( $item->{ tags }->[ 0 ]{ uri },
        'http://example.com/tags.html#tag-perl-list',
        'preview: tag uri built from base_uri' );

    teardown_test_site( $site );
}

sub test_preview_note_matches_publish {
    my $site   = setup_test_site();
    my $config = _preview_config( $site );
    my $tt     = _real_tt();

    mkdir "$site->{ source_dir }/notes" or die "Cannot make notes dir: $!";
    my $source = "$site->{ source_dir }/notes/2024y01m16d_09h00m00s-note.txt";
    open my $fh, '>', $source or die "Cannot write source: $!";
    print $fh "A note with #perl and https://example.com/x\n";
    close $fh;

    my $note = publish_note( $source, $config, $tt );
    my $published = _slurp( $note->{ publication_file } );

    my ( $kind, $item, $html ) = render_source( $source, $config, $tt );

    is( $kind, 'note', 'preview: kind is note' );
    is( $html, $published,
        'preview: note HTML identical to published HTML' );
    is( $item->{ title }, 'note',
        'preview: note title derived from filename (datestamp stripped)' );

    teardown_test_site( $site );
}

sub test_preview_writes_nothing {
    my $site   = setup_test_site();
    my $config = _preview_config( $site );
    my $tt     = _real_tt();

    my $source = "$site->{ source_dir }/2024y02m01d_10h00m00s-nowrite.md";
    open my $fh, '>', $source or die "Cannot write source: $!";
    print $fh "title: No Writes\n\nBody.\n";
    close $fh;

    my $pub_dir = $site->{ publication_dir };
    render_source( $source, $config, $tt );

    ok( !-e "$pub_dir/2024y02m01d_10h00m00s-nowrite.html",
        'preview: no html written' );
    ok( !-d "$pub_dir/_burbleboy",
        'preview: no meta directory created' );

    teardown_test_site( $site );
}

sub test_preview_future_publish_at_renders {
    my $site   = setup_test_site();
    my $config = _preview_config( $site );
    my $tt     = _real_tt();

    my $source = "$site->{ source_dir }/2030y01m01d_00h00m00s-future.md";
    open my $fh, '>', $source or die "Cannot write source: $!";
    print $fh "title: Future Post\npublish_at: 2030-01-01 09:00:00\n\nBody.\n";
    close $fh;

    my ( $kind, $item, $html ) =
        eval { render_source( $source, $config, $tt ) };
    my $err = $@;

    ok( !$err, 'preview: future publish_at does not die' ) or diag $err;
    is( $kind, 'post', 'preview: future post still a post' );
    like( $html, qr/Future Post/, 'preview: future post renders' );
    ok( defined $item->{ publish_at },
        'preview: item keeps publish_at for the caller to report' );

    teardown_test_site( $site );
}

sub test_preview_invalid_publish_at_handling {
    my $site   = setup_test_site();
    my $config = _preview_config( $site );
    my $tt     = _real_tt();

    # Unreadable file: both parsers fail, so _detect_source_kind surfaces
    # the failure instead of silently rendering something else.
    my $source = "$site->{ source_dir }/unreadable-bad.md";
    open my $fh, '>', $source or die "Cannot write source: $!";
    print $fh "title: Unreadable Bad\npublish_at: 2026-02-30\n\nBody.\n";
    close $fh;
    chmod 000, $source;

    SKIP: {
        my $uid = $<;
        skip 'cannot run as root', 1 if $uid == 0;

        my $result = eval { render_source( $source, $config, $tt ); 1 };
        my $err    = $@;

        ok( !$result, 'preview: unreadable file with bad header dies' );
    }

    chmod 0644, $source;

    # A parseable .md file with an invalid publish_at outside the notes dir:
    # post parse fails, note parse succeeds, so the inherited kind-detection
    # fallback (shared with --republish) renders it as a note rather than
    # dying.  Assert that behavior explicitly so it stays intentional.
    my $fallback = "$site->{ source_dir }/2024y03m01d_10h00m00s-bad.md";
    open $fh, '>', $fallback or die "Cannot write source: $!";
    print $fh "title: Bad Date\npublish_at: 2026-02-30\n\nBody.\n";
    close $fh;

    my ( $kind, $item, $html ) =
        eval { render_source( $fallback, $config, $tt ) };
    my $err = $@;

    ok( !$err, 'preview: bad publish_at .md falls back to note render' )
        or diag $err;
    is( $kind, 'note', 'preview: bad-header .md rendered as note (fallback)' );
    like( $html, qr/Bad Date/, 'preview: fallback render includes the text' );

    teardown_test_site( $site );
}

sub test_preview_missing_file_dies {
    my $site   = setup_test_site();
    my $config = _preview_config( $site );
    my $tt     = _real_tt();

    my $result =
        eval { render_source( "$site->{ source_dir }/nope.md", $config, $tt );
        1 };
    my $err = $@;

    ok( !$result, 'preview: missing file dies' );
    like( "$err", qr/not found/i, 'preview: error says not found' );

    teardown_test_site( $site );
}

sub test_preview_unreadable_file_dies {
    my $site   = setup_test_site();
    my $config = _preview_config( $site );
    my $tt     = _real_tt();

    # parse_post/parse_note both die on unreadable files; _detect_source_kind
    # surfaces the failure instead of silently rendering.
    my $source = "$site->{ source_dir }/unreadable.md";
    open my $fh, '>', $source or die "Cannot write source: $!";
    print $fh "title: Unreadable\n\nBody.\n";
    close $fh;
    chmod 000, $source;

    SKIP: {
        my $uid = $<;
        skip 'cannot run as root', 1 if $uid == 0;

        my $result = eval { render_source( $source, $config, $tt ); 1 };
        my $err    = $@;

        ok( !$result, 'preview: unreadable file dies' );
    }

    chmod 0644, $source;
    teardown_test_site( $site );
}