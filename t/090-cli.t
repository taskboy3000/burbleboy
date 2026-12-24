use Modern::Perl '2018';

use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";

use Test2::V0;
use File::Spec;
use TestHelper qw(setup_test_site teardown_test_site test_config);

Main();
exit;

sub Main {
    test_compile();
    test_help_output();
    test_version_output();
    test_unknown_flag();
    test_no_flags_shows_usage();
    test_init_creates_config();
    test_show_conf_with_config();
    test_show_conf_without_config();
    test_publish_all_with_config();
    test_publish_only_posts();
    test_publish_only_notes();
    test_force_flag();
    test_verbose_flag();
    test_prune_cli_flag();
    test_prune_help_output();
    test_lock_file_location();
    test_republish_missing_file_cli();
    test_republish_dryrun_cli();
    test_unpublish_missing_file_cli();
    test_unpublish_bad_extension_cli();
    test_unpublish_dryrun_cli();
    test_unpublish_full_cli();
    test_preview_draft_warns_cli();
    done_testing();
}

sub test_no_flags_shows_usage {
    my $output = `perl "$FindBin::Bin/../bin/burbleboycmd" 2>&1`;
    is( $?, 0, 'no flags exits 0' );
    like( $output, qr/USAGE|COMMAND|OPTIONS/i, 'no flags shows usage' );
}

sub test_init_creates_config {
    my $site = setup_test_site();
    local $ENV{ HOME } = $site->{ tmpdir };

    my $output = `perl "$FindBin::Bin/../bin/burbleboycmd" --init 2>&1`;
    is( $?, 0, '--init exits 0' ) or diag $output;
    ok( -f "$site->{ tmpdir }/.burbleboy.conf",  'config file created' );
    ok( -d "$site->{ tmpdir }/burbleboy/source", 'source directory created' );
    ok( -d "$site->{ tmpdir }/burbleboy/docroot",
        'publication directory created'
    );

    teardown_test_site( $site );
}

sub test_show_conf_with_config {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );
    local $ENV{ HOME } = $site->{ tmpdir };

    my $output = `perl "$FindBin::Bin/../bin/burbleboycmd" --show-conf 2>&1`;
    is( $?, 0, '--show-conf exits 0' ) or diag $output;
    like( $output, qr/base_uri/, '--show-conf shows base_uri' );
    like( $output, qr/example\.com/,
        '--show-conf shows value from config file' );

    teardown_test_site( $site );
}

sub test_show_conf_without_config {
    my $site = setup_test_site();
    local $ENV{ HOME } = $site->{ tmpdir };

    my $output = `perl "$FindBin::Bin/../bin/burbleboycmd" --show-conf 2>&1`;
    is( $?, 0, '--show-conf exits 0' ) or diag $output;
    like(
        $output,
        qr/No configuration file found/,
        '--show-conf mentions no config'
    );
    like( $output, qr/base_uri/, '--show-conf shows default base_uri' );

    teardown_test_site( $site );
}

sub test_prune_cli_flag {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $output = `perl "$FindBin::Bin/../bin/burbleboycmd" --prune 2>&1`;
    is( $?, 0, '--prune exits 0' ) or diag $output;

    teardown_test_site( $site );
}

sub test_prune_help_output {
    my $output = `perl "$FindBin::Bin/../bin/burbleboycmd" --help 2>&1`;
    is( $?, 0, '--help exits 0' );
    like( $output, qr/prune/, '--help mentions --prune' );
}

sub test_lock_file_location {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );
    _write_source_post( $site->{ source_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --publish-all 2>&1`;
    is( $?, 0, '--publish-all exits 0' ) or diag $output;

    ok( -f "$site->{ publication_dir }/.burbleboycmd.lock",
        'lock file created in publication directory'
    );

    teardown_test_site( $site );
}

sub test_republish_missing_file_cli {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $missing = File::Spec->catfile( $site->{ source_dir }, 'no-such-file.md' );
    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --republish "$missing" 2>&1`;
    isnt( $?, 0, '--republish with missing file exits non-zero' );
    like( $output, qr/not found/i, 'reports missing file' );

    teardown_test_site( $site );
}

sub test_republish_dryrun_cli {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );
    _write_source_post( $site->{ source_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $src = File::Spec->catfile( $site->{ source_dir }, '2024y01m15d_12h00m00s-test-post.md' );
    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --republish "$src" --dryrun --v 2>&1`;
    is( $?, 0, '--republish --dryrun exits 0' ) or diag $output;
    like( $output, qr/dryrun|Would republish/i, 'dryrun output mentions republish' );

    teardown_test_site( $site );
}

sub test_unpublish_missing_file_cli {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $missing = File::Spec->catfile( $site->{ source_dir }, 'no-such-file.md' );
    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --unpublish "$missing" 2>&1`;
    isnt( $?, 0, '--unpublish with missing file exits non-zero' );
    like( $output, qr/not found/i, 'reports missing file' );

    teardown_test_site( $site );
}

sub test_unpublish_bad_extension_cli {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $page = File::Spec->catfile( $site->{ source_dir }, 'page.html' );
    open my $fh, '>', $page or die "Cannot write $page: $!";
    print $fh "<html></html>\n";
    close $fh;

    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --unpublish "$page" 2>&1`;
    isnt( $?, 0, '--unpublish with unsupported extension exits non-zero' );
    like( $output, qr/only \.md|supports only/i,
        'reports unsupported extension' );
    ok( -e $page, 'file with unsupported extension untouched' );

    teardown_test_site( $site );
}

sub test_unpublish_dryrun_cli {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );
    _write_source_post( $site->{ source_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $src = File::Spec->catfile( $site->{ source_dir }, '2024y01m15d_12h00m00s-test-post.md' );

    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --publish-all 2>&1`;
    is( $?, 0, '--publish-all exits 0' ) or diag $output;

    $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --unpublish "$src" --dryrun --v 2>&1`;
    is( $?, 0, '--unpublish --dryrun exits 0' ) or diag $output;
    like( $output, qr/dryrun|Would unpublish/i,
        'dryrun output mentions unpublish' );
    ok( -e $src, 'source file still exists after dryrun' );
    ok(
        -e "$site->{ publication_dir }/2024y01m15d_12h00m00s-test-post.html",
        'published HTML still exists after dryrun'
    );
    ok(
        -e
          "$site->{ publication_dir }/_burbleboy/2024y01m15d_12h00m00s-test-post.html.meta.json",
        'meta file still exists after dryrun'
    );
    ok( !-e "$site->{ source_dir }/_unpublished",
        '_unpublished directory not created by dryrun' );

    teardown_test_site( $site );
}

sub test_unpublish_full_cli {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );
    _write_source_post( $site->{ source_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $src = File::Spec->catfile( $site->{ source_dir }, '2024y01m15d_12h00m00s-test-post.md' );

    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --publish-all 2>&1`;
    is( $?, 0, '--publish-all exits 0' ) or diag $output;

    my $original_content = _slurp_cli( $src );

    $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --unpublish "$src" --v 2>&1`;
    is( $?, 0, '--unpublish exits 0' ) or diag $output;
    like( $output, qr/Unpublished/, 'verbose output reports unpublish' );
    ok(
        !-e "$site->{ publication_dir }/2024y01m15d_12h00m00s-test-post.html",
        'published HTML removed'
    );
    ok(
        !-e
          "$site->{ publication_dir }/_burbleboy/2024y01m15d_12h00m00s-test-post.html.meta.json",
        'meta file removed'
    );
    ok( !-e $src, 'source file removed from source directory' );
    ok(
        -e "$site->{ source_dir }/_unpublished/2024y01m15d_12h00m00s-test-post.md",
        'source file moved to _unpublished'
    );
    is( _slurp_cli( "$site->{ source_dir }/_unpublished/2024y01m15d_12h00m00s-test-post.md" ),
        $original_content, 'moved source content is byte-identical'
    );
    unlike( _slurp_cli( "$site->{ publication_dir }/blog.html" ),
        qr/Test Post/, 'blog.html no longer contains the unpublished post'
    );

    $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --unpublish "$src" 2>&1`;
    isnt( $?, 0, 'second --unpublish of moved file exits non-zero' );
    like( $output, qr/not found/i, 'second --unpublish reports missing file' );

    teardown_test_site( $site );
}

sub test_preview_draft_warns_cli {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );

    my $src = File::Spec->catfile(
        $site->{ source_dir }, '2026y12m23d_09h00m00s-draft.md' );
    open my $fh, '>', $src or die "Cannot write $src: $!";
    print $fh "title: CLI Draft Post\npublish_at: draft\n\nBody of the draft.\n";
    close $fh;

    local $ENV{ HOME } = $site->{ tmpdir };

    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --preview "$src" 2>&1`;
    is( $?, 0, '--preview of a draft exits 0' ) or diag $output;
    like( $output, qr/CLI Draft Post/,
        '--preview renders the draft post body' );
    like( $output, qr/publish_at is 'draft'/,
        '--preview warns that the draft is held' );
    ok( !-e File::Spec->catfile( $site->{ publication_dir },
            '2026y12m23d_09h00m00s-draft.html' ),
        '--preview wrote no HTML' );

    teardown_test_site( $site );
}

sub _write_config {
    my ( $dir ) = @_;

    open my $fh, '>', "$dir/.burbleboy.conf"
        or die "Cannot write .burbleboy.conf: $!";
    print $fh <<'END_CONF';
base_uri: http://example.com
title: CLI Test
author_name: Test Author
author_email: test@example.com
source_path: REPLACE_SOURCE
publication_path: REPLACE_PUB
END_CONF
    close $fh;
}

sub _write_source_post {
    my ( $dir, $name, $title ) = @_;
    $name  //= '2024y01m15d_12h00m00s-test-post.md';
    $title //= 'Test Post';
    open my $fh, '>', "$dir/$name" or die "Cannot write $name: $!";
    print $fh "title: $title\n\nBody of $title.\n";
    close $fh;
}

sub _write_source_note {
    my ( $dir, $name ) = @_;
    $name //= '2024y01m15d_13h00m00s-test-note.md';
    open my $fh, '>', "$dir/$name" or die "Cannot write $name: $!";
    print $fh "Note body text.\n";
    close $fh;
}

sub _replace_in_file {
    my ( $file, $old, $new ) = @_;
    open my $fh, '<', $file or die "Cannot read $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;
    $content =~ s/\Q$old\E/$new/g;
    open $fh, '>', $file or die "Cannot write $file: $!";
    print $fh $content;
    close $fh;
}

sub _slurp_cli {
    my ( $file ) = @_;
    open my $fh, '<', $file or die "Cannot read $file: $!";
    my $content = do { local $/; <$fh> };
    close $fh;
    return $content;
}

sub test_compile {
    my $output = `perl -c "$FindBin::Bin/../bin/burbleboycmd" 2>&1`;
    is( $?, 0, 'burbleboycmd compiles' )
        or diag $output;
}

sub test_help_output {
    my $output = `perl "$FindBin::Bin/../bin/burbleboycmd" --help 2>&1`;
    is( $?, 0, '--help exits 0' );
    like( $output, qr/USAGE|COMMAND|OPTIONS/i, '--help shows usage' );
    like( $output, qr/publish-all/,            '--help lists publish-all' );
    like( $output, qr/publish-only-posts/,
        '--help lists publish-only-posts' );
    like( $output, qr/publish-only-notes/,
        '--help lists publish-only-notes' );
}

sub test_version_output {
    my $output = `perl "$FindBin::Bin/../bin/burbleboycmd" --version 2>&1`;
    is( $?, 0, '--version exits 0' );
}

sub test_unknown_flag {
    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --unknown-flag 2>&1`;
    isnt( $?, 0, 'unknown flag exits non-zero' );
}

sub test_publish_all_with_config {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );
    _write_source_post( $site->{ source_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --publish-all 2>&1`;
    is( $?, 0, '--publish-all exits 0' ) or diag $output;

    ok( -e "$site->{ publication_dir }/2024y01m15d_12h00m00s-test-post.html",
        'post HTML file created'
    );

    teardown_test_site( $site );
}

sub test_publish_only_posts {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );
    _write_source_post( $site->{ source_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --publish-only-posts 2>&1`;
    is( $?, 0, '--publish-only-posts exits 0' ) or diag $output;

    ok( -e "$site->{ publication_dir }/2024y01m15d_12h00m00s-test-post.html",
        'post HTML file created from --publish-only-posts'
    );

    teardown_test_site( $site );
}

sub test_publish_only_notes {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );
    _write_source_note( $site->{ source_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --publish-only-notes 2>&1`;
    is( $?, 0, '--publish-only-notes exits 0' ) or diag $output;

    ok( -e "$site->{ publication_dir }", 'publication directory exists' );

    teardown_test_site( $site );
}

sub test_force_flag {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );
    _write_source_post( $site->{ source_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --publish-all --force 2>&1`;
    is( $?, 0, '--publish-all --force exits 0' ) or diag $output;

    ok( -e "$site->{ publication_dir }/2024y01m15d_12h00m00s-test-post.html",
        'post HTML file created with --force'
    );

    teardown_test_site( $site );
}

sub test_verbose_flag {
    my $site = setup_test_site();
    _write_config( $site->{ tmpdir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_SOURCE', $site->{ source_dir } );
    _replace_in_file( "$site->{ tmpdir }/.burbleboy.conf",
        'REPLACE_PUB', $site->{ publication_dir } );
    _write_source_post( $site->{ source_dir } );

    local $ENV{ HOME } = $site->{ tmpdir };

    my $output =
        `perl "$FindBin::Bin/../bin/burbleboycmd" --publish-all --verbose 2>&1`;
    is( $?, 0, '--publish-all --verbose exits 0' ) or diag $output;

    teardown_test_site( $site );
}
