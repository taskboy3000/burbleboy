package Burbleboy::Publish;
use Modern::Perl '2018';

use Exporter qw(import);
use File::Basename qw(basename);
use File::Spec;
use Cwd qw(abs_path);
use Burbleboy::Sanitize qw(sanitize_html);

use URI;

our @EXPORT_OK = qw(
    publish_post publish_note needs_update
    publish_front_page publish_archive_page
    publish_tags_index
    publish_atom_feed publish_json_feed
    publish_notes_roll publish_notes_json
    publish_site_css publish_site_js
    incremental_publish_posts incremental_publish_notes
    try_publish write_meta read_all_meta
    extract_body_from_html fill_body_for_posts fill_body_for_top_n
    run_publish _publish_posts _publish_notes
    prune_orphans regenerate_aggregates
    republish_source unpublish_source render_source is_held
);
our %EXPORT_TAGS = ( all => \@EXPORT_OK );

sub needs_update {
    my ( $source_file, $output_file ) = @_;

    return 1 unless -e $output_file;

    my @source_stat = stat( $source_file ) or return 1;
    my @output_stat = stat( $output_file ) or return 1;

    return $source_stat[ 9 ] > $output_stat[ 9 ];
}

# True when a post must not be published yet: $publish_at is the
# string 'draft' (always held), or a deadline DateTime that has
# not passed yet.  undef means "no hold".  Returns 0 or 1.
sub is_held {
    my ( $publish_at ) = @_;
    return 0 unless defined $publish_at;
    return 1 unless ref $publish_at;    # sentinel: always held
    require DateTime;
    return DateTime->compare(
        $publish_at, DateTime->now( time_zone => 'local' )
    ) > 0;
}

sub _build_template_stash {
    my ( $config, $this_uri ) = @_;

    my $base_uri = $config->{ base_uri } || 'http://localhost/';
    $base_uri =~ s{/$}{};

    my $site_desc = $config->{ site_description } || '';
    unless ( $site_desc ) {
        my $author = $config->{ author_name }  || 'Unknown Author';
        my $email  = $config->{ author_email } || '';
        $site_desc = "This is a blog by $author";
        $site_desc .= " (<a href=\"mailto:$email\">$email</a>)" if $email;
        $site_desc .= '.';
    }

    my $prefix = '';
    if ( $this_uri ) {
        my $base_path = URI->new( $base_uri )->path;
        my $page_path = URI->new( $this_uri )->path;
        ( my $suffix = $page_path ) =~ s{^\Q$base_path\E}{};
        $suffix =~ s{^/}{};
        if ( $suffix ) {
            my $depth = ( $suffix =~ tr{/}{} );
            $prefix = '../' x $depth;
        }
    }

    my $base_uri_slash = $base_uri . '/';

    return {
        frontPage     => { uri => $prefix . 'blog.html' },
        notesRoll     => { uri => $prefix . 'notes_roll.html' },
        archive       => { uri => $prefix . 'archive.html' },
        tagsIndex     => { uri => $prefix . 'tags.html' },
        rssFeed       => { uri => $prefix . 'atom.xml' },
        jsonFeed      => { uri => URI->new( $prefix . 'feed.json' ) },
        notesJSONFeed => { uri => URI->new( $prefix . 'recent_notes.json' ) },
        jsonFeedAbs      => URI->new( $base_uri_slash . 'feed.json' ),
        notesJSONFeedAbs => URI->new( $base_uri_slash . 'recent_notes.json' ),
        siteCSS          => { uri => $prefix . 'css/site.css' },
        siteJS           => { uri => $prefix . 'js/site.js' },
        siteDescription  => $site_desc,
        w3validatorURI   => URI->new( 'https://validator.w3.org/nu/' ),
        thisURI          => $this_uri || URI->new( "$base_uri/" ),
    };
}

sub publish_post {
    my ( $source_file, $config, $tt ) = @_;

    require Burbleboy::Model::Post;
    my $post = Burbleboy::Model::Post::parse_post( $source_file, $config );

    $post->{ body_html } = sanitize_html( $post->{ body_html } );
    $post->{ body }      = $post->{ body_html };

    # meta must record tags in their raw (pre-expansion) form;
    # read_all_meta() expands them on the way back out.
    write_meta( $post, $config, 'post' );

    my $output = _render_item_html(
        $post,
        $config,
        $tt,
        template       => 'single_post.tt',
        active_section => 'blog',
        expand_tags    => 1,
    );

    _write_publication_file( $post->{ publication_file }, $output );

    return $post;
}

sub publish_note {
    my ( $source_file, $config, $tt ) = @_;

    require Burbleboy::Model::Note;
    my $note = Burbleboy::Model::Note::parse_note( $source_file, $config );

    $note->{ body_html } = sanitize_html( $note->{ body_html } );
    $note->{ body }      = $note->{ body_html };

    write_meta( $note, $config, 'note' );

    my $output = _render_item_html(
        $note,
        $config,
        $tt,
        template       => 'note.tt',
        active_section => 'notes_roll',
    );

    my $pub_file = $note->{ publication_file };
    my $pub_dir  = File::Basename::dirname( $pub_file );
    mkdir $pub_dir unless -d $pub_dir;
    _write_publication_file( $pub_file, $output );

    return $note;
}

# Render a parsed post/note hashref to HTML through the real templates.
# Shared by publish_post/publish_note and render_source() (--preview) so
# preview output can never drift from published output.  Mutates $item in
# place (body, optionally tags), exactly as the publish path always did.
sub _render_item_html {
    my ( $item, $config, $tt, %args ) = @_;

    $item->{ tags } = _expand_tags( $item->{ tags }, $config->{ base_uri } )
        if $args{ expand_tags };

    my $stash = _build_template_stash( $config, $item->{ uri } );
    my $output;
    $tt->process(
        $args{ template },
        {   %$stash,
            ( $args{ template } eq 'note.tt'
                ? ( note => $item )
                : ( post => $item ) ),
            config        => $config,
            activeSection => $args{ active_section },
        },
        \$output
    ) or die $tt->error();

    return $output;
}

sub _write_publication_file {
    my ( $pub_file, $output ) = @_;
    open my $fh, '>:utf8', $pub_file or die "Cannot write $pub_file: $!";
    print $fh $output;
    close $fh;
    return 1;
}

# Parse a source file as a post or note and render the HTML it would
# publish to -- without writing anything (no HTML, no meta, no lock).
# Returns ( $kind, $item, $html ).  Dies on unreadable/unparseable source.
sub render_source {
    my ( $source_path, $config, $tt ) = @_;

    die "Source file not found: $source_path" unless -e $source_path;

    my $kind = _detect_source_kind( $source_path, $config );

    my ( $item, %render_args );
    if ( $kind eq 'post' ) {
        require Burbleboy::Model::Post;
        $item = Burbleboy::Model::Post::parse_post( $source_path, $config );
        %render_args = (
            template       => 'single_post.tt',
            active_section => 'blog',
            expand_tags    => 1,
        );
    }
    else {
        require Burbleboy::Model::Note;
        $item = Burbleboy::Model::Note::parse_note( $source_path, $config );
        %render_args = (
            template       => 'note.tt',
            active_section => 'notes_roll',
        );
    }

    $item->{ body_html } = sanitize_html( $item->{ body_html } );
    $item->{ body }      = $item->{ body_html };

    my $html = _render_item_html( $item, $config, $tt, %render_args );

    return ( $kind, $item, $html );
}

# Figure out whether a source file parses as a post or a note.  Files under
# the notes directory are tried as notes first; everything else as posts.
# Dies with both parse errors when neither works.
sub _detect_source_kind {
    my ( $source_path, $config ) = @_;

    require Burbleboy::Model::Post;
    require Burbleboy::Model::Note;

    my $source_dir      = $config->{ source_directory } || $config->{ path };
    my $notes_dir       = $config->{ source_notes_directory }
        || ( $source_dir ? "$source_dir/notes" : undef );
    my $is_under_notes = 0;
    if ( $notes_dir && $source_path =~ /^\Q$notes_dir\E[\/\\]/ ) {
        $is_under_notes = 1;
    }

    my $kind;
    my $err_post;
    my $err_note;

    if ( $is_under_notes ) {
        eval { Burbleboy::Model::Note::parse_note( $source_path, $config ); 1 }
            and $kind = 'note';
        if ( !$kind && $@ ) {
            $err_note = $@;
        }
        unless ($kind) {
            eval { Burbleboy::Model::Post::parse_post( $source_path, $config ); 1 }
                and $kind = 'post';
            $err_post = $@ if !$kind && $@;
        }
    }
    else {
        eval { Burbleboy::Model::Post::parse_post( $source_path, $config ); 1 }
            and $kind = 'post';
        if ( !$kind && $@ ) {
            $err_post = $@;
        }
        unless ($kind) {
            eval { Burbleboy::Model::Note::parse_note( $source_path, $config ); 1 }
                and $kind = 'note';
            $err_note = $@ if !$kind && $@;
        }
    }

    unless ($kind) {
        my $msg = "Cannot parse '$source_path' as post or note.";
        $msg .= "\n  post parse: $err_post" if $err_post;
        $msg .= "\n  note parse: $err_note" if $err_note;
        die "$msg\n";
    }

    return $kind;
}

sub publish_front_page {
    my ( $config, $tt, $posts ) = @_;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';

    $posts //= [];
    my @sorted = sort { $b->{ date } cmp $a->{ date } } @$posts;
    my $max    = $config->{ show_max_posts } || 5;
    my @shown  = @sorted > $max ? @sorted[ 0 .. $max - 1 ] : @sorted;

    my $all_notes = read_all_meta( $config, 'note' );
    my @notes     = sort { $b->{ date } <=> $a->{ date } } @$all_notes;
    my $max_notes = $config->{ show_max_posts } || 3;
    my @recent =
          @notes > $max_notes
        ? @notes[ 0 .. $max_notes - 1 ]
        : @notes;
    fill_body_for_posts( \@recent, $pub_dir );

    $_->{ item_type } = 'post' for @shown;
    $_->{ item_type } = 'note' for @recent;

    my @combined = sort {
        my $ea = $a->{ utc_date } ? $a->{ utc_date }->epoch : undef;
        my $eb = $b->{ utc_date } ? $b->{ utc_date }->epoch : undef;
        if ( defined $ea && defined $eb ) {
            return $eb <=> $ea;
        }
        my $da = $a->{ date };
        my $db = $b->{ date };
        ( $db =~ /^\d+$/ && $da =~ /^\d+$/ )
            ? $db <=> $da
            : ( $db || '' ) cmp( $da || '' );
    } ( @shown, @recent );

    my $total_max = $max;
    @combined = splice( @combined, 0, $total_max )
        if @combined > $total_max;

    my $output;
    my $stash = _build_template_stash( $config );
    $tt->process(
        'front_page.tt',
        {   %$stash,
            posts         => \@combined,
            config        => $config,
            section_title => 'Latest',
            activeSection => 'blog',
        },
        \$output
    ) or die $tt->error();

    open my $fh, '>:utf8', "$pub_dir/blog.html"
        or die "Cannot write blog.html: $!";
    print $fh $output;
    close $fh;

    my $index_file = "$pub_dir/index.html";
    if ( -l $index_file || !-e $index_file ) {
        unlink $index_file if -l $index_file;
        symlink 'blog.html', $index_file
            or warn "Cannot create index.html symlink: $!";
    }

    return 1;
}

sub _note_fallback_title {
    my ( $note ) = @_;
    my $body = $note->{ body } || '';
    $body =~ s/^\s+//;
    $body =~ s/\s+$//;
    my ( $first ) = $body =~ /^(.{1,80})/;
    return defined $first ? "$first..." : '(untitled note)';
}

sub publish_tags_index {
    my ( $config, $tt, $posts, $notes ) = @_;

    $posts //= [];
    $notes //= [];
    my %tag_links;
    for my $post ( @$posts ) {
        my $tags = $post->{ tags } or next;
        for my $tag ( @$tags ) {
            my $tag_name = ref $tag ? $tag->{ name } : $tag;
            my $normalized =
                ref $tag
                ? ( $tag->{ normalized_name } || lc( $tag->{ name } ) )
                : lc( $tag_name );
            my $letter = uc( substr( $normalized, 0, 1 ) );
            $letter = '#' if $letter !~ /^[A-Z]$/;
            push @{ $tag_links{ $letter }{ $normalized } },
                { uri => $post->{ uri }, title => $post->{ title } };
        }
    }
    for my $note ( @$notes ) {
        my $tags = $note->{ tags } or next;
        for my $tag ( @$tags ) {
            my $tag_name = ref $tag ? $tag->{ name } : $tag;
            my $normalized =
                ref $tag
                ? ( $tag->{ normalized_name } || lc( $tag->{ name } ) )
                : lc( $tag_name );
            my $letter = uc( substr( $normalized, 0, 1 ) );
            $letter = '#' if $letter !~ /^[A-Z]$/;
            push @{ $tag_links{ $letter }{ $normalized } },
                {
                uri   => $note->{ uri },
                title => $note->{ title } || _note_fallback_title( $note )
                };
        }
    }

    my %tag_anchors;
    for my $letter ( keys %tag_links ) {
        for my $tag ( keys %{ $tag_links{$letter} } ) {
            $tag_anchors{ $tag } = _anchor_encode( $tag );
        }
    }

    my $output;
    my $stash = _build_template_stash( $config );
    $tt->process(
        'tags.tt',
        {   %$stash,
            tag_links     => \%tag_links,
            tag_anchors   => \%tag_anchors,
            tag_letters   => [ 'A' .. 'Z', '#' ],
            config        => $config,
            activeSection => 'tags'
        },
        \$output
    ) or die $tt->error();

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    open my $fh, '>:utf8', "$pub_dir/tags.html"
        or die "Cannot write tags.html: $!";
    print $fh $output;
    close $fh;
    return 1;
}

sub publish_archive_page {
    my ( $config, $tt, $posts ) = @_;

    $posts //= [];
    my @sorted = sort { $a->{ date } cmp $b->{ date } } @$posts;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    my $output;
    my $stash = _build_template_stash( $config );
    $tt->process(
        'archive.tt',
        {   %$stash,
            posts         => \@sorted,
            config        => $config,
            activeSection => 'archive'
        },
        \$output
    ) or die $tt->error();

    open my $fh, '>:utf8', "$pub_dir/archive.html"
        or die "Cannot write archive.html: $!";
    print $fh $output;
    close $fh;
    return 1;
}

sub _strip_invalid_xml_chars {
    my ( $text ) = @_;
    return '' unless defined $text;
    # Strip C0/C1 control chars and DEL, but keep the characters valid per
    # XML 1.0 (5th edition): #x9 | #xA | #xD | [#x20-#xD7FF] |
    # [#xE000-#xFFFD] | [#x10000-#x10FFFF] (includes emoji and other
    # supplementary-plane characters, which the old range-based regex
    # silently dropped).
    $text =~ s/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F]//g;
    return $text;
}

sub _escape_cdata {
    my ( $text ) = @_;
    return '' unless defined $text;
    $text = _strip_invalid_xml_chars( $text );
    $text =~ s/]]>/]]]]><![CDATA[>/g;
    return $text;
}

sub publish_atom_feed {
    my ( $config, $tt, $posts ) = @_;

    $posts //= [];
    my @sorted = sort { $b->{ date } cmp $a->{ date } } @$posts;

    require DateTime;
    require DateTime::Format::W3CDTF;
    my $parser    = DateTime::Format::W3CDTF->new;
    my $now_dt    = DateTime->now( time_zone => 'local' );
    my $timestamp = $parser->format_datetime( $now_dt );

    my @feed_posts;
    for my $post ( @sorted ) {
        push @feed_posts,
            {
            title               => _escape_cdata( $post->{ title } ),
            uri                 => $post->{ uri },
            published_timestamp => $post->{ date },
            updated_timestamp   => $post->{ date },
            body                => _escape_cdata( $post->{ body_html } ),
            };
    }

    my $output;
    $tt->process(
        'feed.tt',
        {   posts       => \@feed_posts,
            config      => $config,
            timestamp   => $timestamp,
            feed_title  => _escape_cdata( $config->{ title } ),
            feed_author => _escape_cdata( $config->{ author_name } ),
            feed_email  => _escape_cdata( $config->{ author_email } ),
        },
        \$output
    ) or die $tt->error();

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    open my $fh, '>:utf8', "$pub_dir/atom.xml"
        or die "Cannot write atom.xml: $!";
    print $fh $output;
    close $fh;
    return 1;
}

sub publish_json_feed {
    my ( $config, $tt, $posts ) = @_;

    $posts //= [];
    my @sorted = sort { $b->{ date } cmp $a->{ date } } @$posts;
    my $max    = $config->{ show_max_posts } || 10;
    my @shown  = @sorted > $max ? @sorted[ 0 .. $max - 1 ] : @sorted;

    require JSON;

    my @items;
    for my $post ( @shown ) {
        push @items,
            {
            id             => $post->{ uri },
            url            => $post->{ uri },
            title          => $post->{ title },
            content_html   => $post->{ body_html },
            date_published => $post->{ date },
            };
    }

    my $feed = JSON::encode_json(
        {   version       => 'https://jsonfeed.org/version/1.1',
            title         => $config->{ title },
            home_page_url => $config->{ base_uri },
            feed_url      => $config->{ base_uri } . '/feed.json',
            items         => \@items,
        }
    );

    my $pub_dir =
           $config->{ publication_path }
        || $config->{ publication_directory }
        || '.';
    open my $fh, '>', "$pub_dir/feed.json"
        or die "Cannot write feed.json: $!";
    print $fh $feed;
    close $fh;
    return 1;
}

sub publish_notes_roll {
    my ( $config, $tt, $notes ) = @_;

    $notes //= [];
    my @sorted = sort { $b->{ date } <=> $a->{ date } } @$notes;

    my $output;
    my $stash = _build_template_stash( $config );
    $tt->process(
        'notes_roll.tt',
        {   %$stash,
            notes         => \@sorted,
            config        => $config,
            activeSection => 'notes_roll'
        },
        \$output
    ) or die $tt->error();

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    open my $fh, '>:utf8', "$pub_dir/notes_roll.html"
        or die "Cannot write notes_roll.html: $!";
    print $fh $output;
    close $fh;
    return 1;
}

sub publish_notes_json {
    my ( $config, $tt, $notes ) = @_;

    $notes //= [];
    my @sorted = sort { $b->{ date } <=> $a->{ date } } @$notes;
    my $max    = $config->{ show_max_posts } || 20;
    my @shown  = @sorted > $max ? @sorted[ 0 .. $max - 1 ] : @sorted;

    require JSON;

    my @items;
    for my $note ( @shown ) {
        my $title = $note->{ title }
            || _note_fallback_title( $note );
        push @items,
            {
            id             => $note->{ uri },
            url            => $note->{ uri },
            title          => $title,
            content_html   => $note->{ body_html },
            date_published => _rfc3339_note_date( $note ),
            };
    }

    my $base_uri = $config->{ base_uri } || 'http://localhost/';
    $base_uri =~ s{/$}{};
    my $feed = JSON::encode_json(
        {   version       => 'https://jsonfeed.org/version/1.1',
            title         => $config->{ title } || 'Notes',
            home_page_url => $base_uri,
            feed_url      => $base_uri . '/recent_notes.json',
            items         => \@items,
        }
    );

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    open my $fh, '>', "$pub_dir/recent_notes.json"
        or die "Cannot write recent_notes.json: $!";
    print $fh $feed;
    close $fh;
    return 1;
}

sub publish_site_css {
    my ( $config, $tt ) = @_;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    my $css_dir = "$pub_dir/css";
    mkdir $css_dir unless -d $css_dir;

    my $output;
    $tt->process( 'site_css.tt', { config => $config }, \$output )
        or die $tt->error();

    open my $fh, '>:utf8', "$css_dir/site.css"
        or die "Cannot write site.css: $!";
    print $fh $output;
    close $fh;
    return 1;
}

sub publish_site_js {
    my ( $config, $tt ) = @_;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    my $js_dir = "$pub_dir/js";
    mkdir $js_dir unless -d $js_dir;

    my $stash = _build_template_stash( $config );
    my $output;
    $tt->process( 'site_js.tt', { %$stash, config => $config }, \$output )
        or die $tt->error();

    open my $fh, '>:utf8', "$js_dir/site.js"
        or die "Cannot write site.js: $!";
    print $fh $output;
    close $fh;
    return 1;
}

sub incremental_publish_posts {
    my ( $config, $tt, $source_dir, $force, $verbose, $dryrun ) = @_;

    opendir my $dh, $source_dir or die "Cannot read $source_dir: $!";
    my @files =
        grep { /\.(?:md|markdown)$/i && -f "$source_dir/$_" } readdir( $dh );
    closedir $dh;

    require Burbleboy::Model::Post;
    my @published;
    for my $file ( @files ) {
        next if $file =~ /^\./;
        if ( $file =~ /[[:cntrl:]]/ ) {
            warn
                "Skipping $file (corrupt filename: contains control characters)\n";
            next;
        }
        my $source_file = "$source_dir/$file";

        my $post = eval {
            Burbleboy::Model::Post::parse_post( $source_file, $config );
        };
        if ( $@ ) { warn "Skipping $file: $@" if $verbose; next; }

        if ( is_held( $post->{ publish_at } ) ) {
            say "Skipping $file (held by publish_at)" if $verbose;
            next;
        }

        unless ( $force
            || needs_update( $source_file, $post->{ publication_file } ) )
        {
            say "Skipping $file (up-to-date)" if $verbose;
            next;
        }

        if ( $dryrun ) {
            say "(dryrun) Would publish: $file";
            push @published, $post;
            next;
        }

        my $result = eval { publish_post( $source_file, $config, $tt ) };
        if ( $@ ) { warn "Error publishing $file: $@" if $verbose; next; }

        push @published, $result;
        say "Published: $file" if $verbose;
    }

    return \@published;
}

sub incremental_publish_notes {
    my ( $config, $tt, $notes_dir, $force, $verbose, $dryrun ) = @_;

    return [] unless -d $notes_dir;

    opendir my $dh, $notes_dir or die "Cannot read $notes_dir: $!";
    my @files =
        grep { /\.(?:txt|md|markdown)$/i && -f "$notes_dir/$_" }
        readdir( $dh );
    closedir $dh;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';

    require Burbleboy::Model::Note;
    my @published;
    for my $file ( @files ) {
        next if $file =~ /^\./;
        if ( $file =~ /[[:cntrl:]]/ ) {
            warn
                "Skipping $file (corrupt filename: contains control characters)\n";
            next;
        }
        my $source_file = "$notes_dir/$file";

        my $note = eval {
            Burbleboy::Model::Note::parse_note( $source_file, $config );
        };
        if ( $@ ) { warn "Skipping note $file: $@" if $verbose; next; }

        my $pub_file = $note->{ publication_file };
        unless ( $force || needs_update( $source_file, $pub_file ) ) {
            say "Skipping note $file (up-to-date)" if $verbose;
            next;
        }

        if ( $dryrun ) {
            say "(dryrun) Would publish note: $file";
            push @published, $note;
            next;
        }

        my $result = eval { publish_note( $source_file, $config, $tt ) };
        if ( $@ ) {
            warn "Error publishing note $file: $@" if $verbose;
            next;
        }

        push @published, $result;
        say "Published note: $file" if $verbose;
    }

    return \@published;
}

sub _slurp {
    my ( $file ) = @_;
    open my $fh, '<:raw', $file or return;
    local $/;
    my $content = <$fh>;
    close $fh;
    return $content;
}

sub _slurp_utf8 {
    my ( $file ) = @_;
    open my $fh, '<:encoding(UTF-8)', $file or return;
    local $/;
    my $content = <$fh>;
    close $fh;
    return $content;
}

sub extract_body_from_html {
    my ( $html_file ) = @_;
    my $html = _slurp_utf8( $html_file ) or return undef;

    if ( $html =~ m{<!-- POST_BODY_START -->(.*?)<!-- POST_BODY_END -->}s ) {
        my $body = $1;
        $body =~ s{^\s*<div class="(?:body\s+)?e-content">(.*)</div>\s*$}
                   {$1}s;
        return $body;
    }

    if ( $html =~ m{<div class="body e-content">(.*?)</div>}s ) {
        return $1;
    }

    if ( $html =~ m{<div class="e-content">(.*?)</div>}s ) {
        return $1;
    }

    return undef;
}

sub fill_body_for_posts {
    my ( $posts, $pub_dir ) = @_;
    for my $post ( @$posts ) {
        next if $post->{ body_html } && length( $post->{ body_html } );
        my $html_file = "$pub_dir/$post->{published_filename}";
        my $body      = extract_body_from_html( $html_file );
        if ( defined $body ) {
            $post->{ body_html } = $body;
            $post->{ body }      = $body;
        }
    }
    return $posts;
}

sub fill_body_for_top_n {
    my ( $posts, $pub_dir, $n ) = @_;
    $n //= scalar @$posts;
    my $count = 0;
    for my $post ( @$posts ) {
        last if $count >= $n;
        next if $post->{ body_html } && length( $post->{ body_html } );
        my $html_file = "$pub_dir/$post->{published_filename}";
        my $body      = extract_body_from_html( $html_file );
        if ( defined $body ) {
            $post->{ body_html } = $body;
            $post->{ body }      = $body;
        }
        $count++;
    }
    return $posts;
}

# Percent-encode a tag name for use inside a URL fragment.  Everything
# outside [A-Za-z0-9\-_.] becomes %XX (UTF-8 bytes), so the anchor is
# safe inside an href attribute (no raw spaces, quotes, or #).
sub _anchor_encode {
    my ( $str ) = @_;
    require Encode;
    my $bytes = Encode::encode( 'UTF-8', $str );
    return join '',
        map {
            /[A-Za-z0-9\-_.]/ ? $_ : sprintf( '%%%02X', ord( $_ ) )
        } split( //, $bytes );
}

# Browsers percent-decode a URL fragment exactly once before matching it
# against element ids (HTML spec: "let fragid bytes be the result of
# percent-decoding fragid").  The tags.tt anchor id therefore carries the
# literal _anchor_encode() output (e.g. tag-air%20conditioning-list, which
# is a valid HTML5 id since it contains no whitespace), and a link to it
# must escape that id's own % signs so the browser's single decode lands on
# the literal id rather than decoding %20 to a space.  Without this, every
# multi-word tag link (air conditioning, atari 2600, ...) would dangle.
sub _tag_anchor_fragment {
    my ( $tag ) = @_;
    my $encoded = _anchor_encode( lc( $tag ) );
    $encoded =~ s/%/%25/g;
    return $encoded;
}

sub _expand_tags {
    my ( $tags, $base_uri ) = @_;
    $base_uri ||= 'http://localhost/';
    $base_uri =~ s{/$}{};
    return [
        map {
            my $tag = $_;
            {   name            => $tag,
                normalized_name => lc( $tag ),
                uri =>
                  $base_uri
                  . '/tags.html#tag-'
                  . _tag_anchor_fragment( $tag )
                  . '-list'
            }
        } @{ $tags // [] }
    ];
}

sub _meta_filepath {
    my ( $pub_filename, $pub_dir ) = @_;
    return "$pub_dir/_burbleboy/$pub_filename.meta.json";
}

sub read_all_meta {
    my ( $config, $type ) = @_;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    my $meta_dir = "$pub_dir/_burbleboy";
    return [] unless -d $meta_dir;

    require File::Find;
    my @files;
    File::Find::find(
        sub {
            return unless /\.meta\.json$/ && -f $_;
            push @files, $File::Find::name;
        },
        $meta_dir
    );

    require JSON;
    my $base_uri = $config->{ base_uri } || 'http://localhost/';

    my @results;
    for my $file ( @files ) {
        my $meta = eval { JSON::decode_json( _slurp( $file ) ) };
        if ( $@ || !$meta ) {
            warn "Skipping corrupt meta file: $file\n";
            next;
        }
        next if $type && $meta->{ type } ne $type;

        my $html_file = "$pub_dir/$meta->{published_filename}";
        next unless -e $html_file;

        $meta->{ body }      = '';
        $meta->{ body_html } = '';

        if ( $meta->{ type } eq 'post' ) {
            require DateTime::Format::W3CDTF;
            my $parser = DateTime::Format::W3CDTF->new;
            my $dt     = $parser->parse_datetime( $meta->{ date } );
            $dt->set_time_zone( 'UTC' );
            $meta->{ utc_date }   = $dt;
            $meta->{ year }       = $dt->year;
            $meta->{ month }      = sprintf( '%02d', $dt->month );
            $meta->{ month_name } = $dt->month_name;
            $meta->{ day }        = sprintf( '%02d', $dt->day );
        } else {
            require DateTime;
            my $dt = DateTime->from_epoch(
                epoch     => $meta->{ date },
                time_zone => 'UTC'
            );
            $meta->{ utc_date }      = $dt;
            $meta->{ date_as_mysql } = $dt->strftime( '%Y-%m-%d %H:%M:%S' );
        }

        $meta->{ tags } = _expand_tags( $meta->{ tags }, $base_uri );

        unless ( $meta->{ title } ) {
            require Burbleboy::Model::Note;
            $meta->{ title } =
                Burbleboy::Model::Note::make_title( $meta->{ source_file } )
                if $meta->{ source_file };
        }

        push @results, $meta;
    }

    my %seen_source;
    for my $meta ( @results ) {
        my $key = $meta->{ source_file } || $meta->{ uri };
        next unless $key;
        if ( my $existing = $seen_source{ $key } ) {
            my $d1 = $meta->{ date };
            my $d2 = $existing->{ date };
            if ( defined $d1 && defined $d2 ) {
                if ( $d1 =~ /^\d+$/ && $d2 =~ /^\d+$/ ) {
                    next unless $d1 > $d2;
                } else {
                    next unless $d1 gt $d2;
                }
            }
        }
        $seen_source{ $key } = $meta;
    }
    @results = values %seen_source;

    my $date_cmp = sub {
        my ( $x, $y ) = @_;
        return 0 unless defined $x && defined $y;
        return $x <=> $y if $x =~ /^\d+$/ && $y =~ /^\d+$/;
        return $x cmp $y;
    };
    @results = sort {
        $date_cmp->( $b->{ date }, $a->{ date } )
            || ( $a->{ title } || '' ) cmp( $b->{ title } || '' )
    } @results;

    return \@results;
}

sub write_meta {
    my ( $item, $config, $type ) = @_;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    my $meta_dir = "$pub_dir/_burbleboy";

    my $filename;
    if ( $type eq 'post' ) {
        $filename = $item->{ published_filename };
    } else {
        $filename = $item->{ published_filename }
            || basename( $item->{ publication_file } );
    }

    my $meta = { type => $type };
    if ( $type eq 'post' ) {
        $meta->{ title }              = $item->{ title };
        $meta->{ date }               = $item->{ date };
        $meta->{ uri }                = $item->{ uri };
        $meta->{ tags }               = $item->{ tags };
        $meta->{ reading_time }       = $item->{ reading_time };
        $meta->{ id }                 = $item->{ id };
        $meta->{ description }        = $item->{ description };
        $meta->{ published_filename } = $filename;
        $meta->{ source_file }        = $item->{ source_file };
    } else {
        $meta->{ title }              = $item->{ title };
        $meta->{ date }               = $item->{ date };
        $meta->{ uri }                = $item->{ uri };
        $meta->{ tags }               = $item->{ tags };
        $meta->{ id }                 = $item->{ id };
        $meta->{ published_filename } = $filename;
        $meta->{ source_file }        = $item->{ source_file };
    }

    require JSON;
    my $json = JSON::encode_json( $meta );

    my $tmp   = "$meta_dir/$filename.meta.json.tmp";
    my $final = "$meta_dir/$filename.meta.json";
    File::Path::mkpath( File::Basename::dirname( $tmp ) );
    open my $fh, '>', $tmp or die "Cannot write $tmp: $!";
    print $fh $json;
    close $fh;
    rename( $tmp, $final ) or die "Cannot rename $tmp to $final: $!";

    return 1;
}

sub try_publish {
    my ( $label, $sub, $verbose ) = @_;

    my $result = eval { $sub->() };
    if ( $@ ) {
        warn "Error $label: $@" if $verbose;
        return;
    }

    return $result;
}

sub run_publish {
    my ( $config, $tt, $opts ) = @_;

    my $source_dir = $config->{ source_directory } || $config->{ path };
    die "Source directory not found: $source_dir" unless -d $source_dir;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';

    my $do_posts;
    my $do_notes;

    if ( $opts->{ publish_new } ) {
        $do_posts = !$opts->{ publish_only_notes };
        $do_notes = !$opts->{ publish_only_posts };
    } else {
        $do_posts =
               $opts->{ publish_all }
            || $opts->{ publish_only_posts }
            || ( !$opts->{ publish_only_posts }
            && !$opts->{ publish_only_notes } );
        $do_notes = $opts->{ publish_all } || $opts->{ publish_only_notes };
    }

    my $posts = [];
    my $notes = [];

    if ( $do_posts ) {
        if ( $opts->{ publish_new } ) {
            $posts = incremental_publish_posts(
                $config, $tt, $source_dir,
                $opts->{ force },
                $opts->{ verbose },
                $opts->{ dryrun }
            );
        } else {
            $posts = _publish_posts(
                $config, $tt, $source_dir,
                $opts->{ verbose },
                $opts->{ dryrun },
                $opts->{ force }
            );
        }
    }

    if ( $do_notes ) {
        my $notes_dir = $config->{ source_notes_directory }
            || "$source_dir/notes";
        if ( $opts->{ publish_new } ) {
            $notes = incremental_publish_notes(
                $config, $tt, $notes_dir,
                $opts->{ force },
                $opts->{ verbose },
                $opts->{ dryrun }
            );
        } else {
            $notes = _publish_notes(
                $config, $tt, $source_dir,
                $opts->{ verbose },
                $opts->{ dryrun },
                $opts->{ force }
            );
        }
    }

    if ( $opts->{ dryrun } ) {
        my @pages;
        push @pages, 'blog.html'         if $do_posts;
        push @pages, 'archive.html'      if $do_posts;
        push @pages, 'tags.html'         if $do_posts || $do_notes;
        push @pages, 'atom.xml'          if $do_posts;
        push @pages, 'feed.json'         if $do_posts;
        push @pages, 'notes_roll.html'   if $do_notes;
        push @pages, 'recent_notes.json' if $do_notes;
        push @pages, 'css/site.css'      if $do_posts || $do_notes;
        push @pages, 'js/site.js'        if $do_posts || $do_notes;
        say "(dryrun) Would regenerate: " . join( ', ', @pages ) if @pages;
        return;
    }

    publish_site_css( $config, $tt );
    publish_site_js( $config, $tt );

    if ( $do_posts || $do_notes ) {
        if ( $opts->{ publish_new } ) {
            if ( @$posts || @$notes ) {
                regenerate_aggregates( $config, $tt );
            } elsif ( $opts->{ verbose } ) {
                if ( $do_posts && !$do_notes ) {
                    say "No new posts; skipping aggregate regeneration.";
                } elsif ( $do_notes && !$do_posts ) {
                    say "No new notes; skipping aggregate regeneration.";
                } else {
                    say
                        "No new posts or notes; skipping aggregate regeneration.";
                }
            }
        } else {
            my $all_posts = read_all_meta( $config, 'post' );
            my $all_notes = read_all_meta( $config, 'note' );
            if ( @$all_posts || @$all_notes ) {
                regenerate_aggregates( $config, $tt );
            } else {
                if ( $do_posts ) {
                    publish_front_page( $config, $tt, $posts );
                    publish_archive_page( $config, $tt, $posts );
                    publish_atom_feed( $config, $tt, $posts );
                    publish_json_feed( $config, $tt, $posts );
                }
                if ( $do_notes ) {
                    publish_notes_roll( $config, $tt, $notes );
                    publish_notes_json( $config, $tt, $notes );
                }
                publish_tags_index( $config, $tt, $posts, $notes );
            }
        }
    }
}

sub _publish_posts {
    my ( $config, $tt, $source_dir, $verbose, $dryrun, $force ) = @_;

    opendir my $dh, $source_dir or die "Cannot read $source_dir: $!";
    my @files =
        grep { /\.(?:md|markdown)$/i && -f "$source_dir/$_" } readdir( $dh );
    closedir $dh;

    require Burbleboy::Model::Post;
    my @posts;
    for my $file ( @files ) {
        next if $file =~ /^\./;
        if ( $file =~ /[[:cntrl:]]/ ) {
            warn
                "Skipping $file (corrupt filename: contains control characters)\n";
            next;
        }
        my $source_file = "$source_dir/$file";

        my $post = eval {
            Burbleboy::Model::Post::parse_post( $source_file, $config );
        };
        if ( $@ ) { warn "Skipping $file: $@" if $verbose; next; }

        if ( is_held( $post->{ publish_at } ) ) {
            say "Skipping $file (held by publish_at)" if $verbose;
            next;
        }

        unless ( $force
            || needs_update( $source_file, $post->{ publication_file } ) )
        {
            say "Skipping $file (up-to-date)" if $verbose;
            next;
        }

        if ( $dryrun ) {
            say "(dryrun) Would publish: $file";
            push @posts, $post;
            next;
        }

        my $result = eval { publish_post( $source_file, $config, $tt ) };
        if ( $@ ) {
            warn "Error publishing $file: $@" if $verbose;
            next;
        }
        push @posts, $result;
        say "Published: $file" if $verbose;
    }

    return \@posts;
}

sub _publish_notes {
    my ( $config, $tt, $source_dir, $verbose, $dryrun, $force ) = @_;

    my $notes_dir = $config->{ source_notes_directory }
        || "$source_dir/notes";
    return [] unless -d $notes_dir;

    opendir my $dh, $notes_dir or die "Cannot read $notes_dir: $!";
    my @files = grep { /\.(?:txt|md|markdown)$/i && -f "$notes_dir/$_" }
        readdir( $dh );
    closedir $dh;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';

    require Burbleboy::Model::Note;
    my @notes;
    for my $file ( @files ) {
        next if $file =~ /^\./;
        if ( $file =~ /[[:cntrl:]]/ ) {
            warn
                "Skipping note $file (corrupt filename: contains control characters)\n";
            next;
        }
        my $source_file = "$notes_dir/$file";

        my $note = eval {
            Burbleboy::Model::Note::parse_note( $source_file, $config );
        };
        if ( $@ ) { warn "Skipping note $file: $@" if $verbose; next; }

        my $pub_file = $note->{ publication_file };
        unless ( $force || needs_update( $source_file, $pub_file ) ) {
            say "Skipping note $file (up-to-date)" if $verbose;
            next;
        }

        if ( $dryrun ) {
            say "(dryrun) Would publish note: $file";
            push @notes, $note;
            next;
        }

        my $result = eval { publish_note( $source_file, $config, $tt ) };
        if ( $@ ) {
            warn "Error publishing note $file: $@" if $verbose;
            next;
        }
        push @notes, $result;
        say "Published note: $file" if $verbose;
    }

    return \@notes;
}

sub _rfc3339_note_date {
    my ( $note ) = @_;
    if ( $note->{ utc_date } ) {
        return
              $note->{ utc_date }->ymd . 'T'
            . $note->{ utc_date }->hms
            . '+00:00';
    }
    require DateTime;
    my $dt =
        DateTime->from_epoch( epoch => $note->{ date }, time_zone => 'UTC' );
    return $dt->ymd . 'T' . $dt->hms . '+00:00';
}

sub _meta_date_cmp {
    my ( $a, $b ) = @_;
    my $da = $a->{ date };
    my $db = $b->{ date };
    return 0 unless defined $da && defined $db;
    if ( $da =~ /^\d+$/ && $db =~ /^\d+$/ ) {
        return $da <=> $db;
    }
    return $da cmp $db;
}

sub _prune_one {
    my ( $meta, $meta_file, $html_file, $verbose, $dryrun ) = @_;
    if ( $verbose ) {
        my $label = $meta->{ title } || $meta->{ published_filename };
        say "Pruned: $label";
    }
    unless ( $dryrun ) {
        unlink $html_file if -e $html_file;
        unlink $meta_file if -e $meta_file;
    }
}

# Scan $meta_dir for meta entries whose source_file matches $source_path.
# abs_path() normalization on both sides (resolves symlinks); falls back to
# raw string equality when abs_path fails.  Returns a list of
# [ $meta_file_path, $meta_hashref ] pairs, possibly empty.
sub _find_meta_for_source {
    my ( $meta_dir, $source_path ) = @_;

    return () unless -d $meta_dir;

    require File::Find;
    require JSON;

    my $want = abs_path( $source_path ) // $source_path;

    my @hits;
    File::Find::find(
        sub {
            return unless /\.meta\.json$/ && -f $_;
            my $meta_file = $File::Find::name;
            my $meta = eval { JSON::decode_json( _slurp( $meta_file ) ) };
            if ( $@ || !$meta ) {
                warn "Skipping corrupt meta file: $meta_file\n";
                return;
            }
            my $have =
                abs_path( $meta->{ source_file } // '' )
              // ( $meta->{ source_file } // '' );
            return unless defined $have && length $have && $have eq $want;
            push @hits, [ $meta_file, $meta ];
        },
        $meta_dir
    );

    return @hits;
}

# Delete one or more [ $meta_file, $meta ] entries: unlink the published
# HTML (in $pub_dir, named by $meta->{published_filename}) and the meta
# file, via _prune_one.  Respects $dryrun (reports but does not delete).
# Returns the number of entries processed.
sub _delete_published_entries {
    my ( $entries, $pub_dir, $verbose, $dryrun ) = @_;

    my $deleted = 0;
    for my $entry ( @{$entries} ) {
        my ( $meta_file, $meta ) = @$entry;
        my $html_file = "$pub_dir/$meta->{published_filename}";
        _prune_one( $meta, $meta_file, $html_file, $verbose, $dryrun );
        $deleted++;
    }
    return $deleted;
}

sub prune_orphans {
    my ( $config, $verbose, $dryrun ) = @_;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    my $meta_dir = "$pub_dir/_burbleboy";
    return 0 unless -d $meta_dir;

    require File::Find;
    my @meta_files;
    File::Find::find(
        sub {
            return unless /\.meta\.json$/ && -f $_;
            push @meta_files, $File::Find::name;
        },
        $meta_dir
    );

    require JSON;
    my $pruned = 0;

    my %by_source;
    for my $meta_file ( @meta_files ) {
        my $meta = eval { JSON::decode_json( _slurp( $meta_file ) ) };
        if ( $@ || !$meta ) {
            warn "Skipping corrupt meta file: $meta_file\n" if $verbose;
            next;
        }
        push @{ $by_source{ $meta->{ source_file } || '' } },
            [ $meta_file, $meta ];
    }

    for my $source ( keys %by_source ) {
        my @entries = @{ $by_source{ $source } };

        if ( !$source || !-e $source ) {
            $pruned +=
              _delete_published_entries( \@entries, $pub_dir, $verbose,
                $dryrun );
        } elsif ( @entries > 1 ) {
            # One source produced more than one published file.  This
            # happens when the published filename is derived from the
            # source mtime (no `time:` header, no date in the filename):
            # editing the source changes the mtime, so a republish writes
            # a new filename and orphans the old one.  Keep the entry the
            # CURRENT source produces now (re-parse it); delete the rest.
            # If the current filename matches none -- the source changed
            # but has not been republished yet -- fall back to keeping the
            # newest by date, exactly as before.
            my $current_fn = _current_published_filename( $source, $config );
            my @to_delete;
            if ( defined $current_fn ) {
                my @match =
                    grep { ( $_->[1]{published_filename} // '' ) eq $current_fn }
                    @entries;
                if (@match) {
                    my %keep;
                    for my $e (@match) {
                        $keep{ $e->[0] } = 1;
                    }
                    @to_delete =
                        grep { !$keep{ $_->[0] } } @entries;
                }
            }
            if ( !@to_delete ) {
                my @sorted =
                    sort { _meta_date_cmp( $b->[ 1 ], $a->[ 1 ] ) } @entries;
                shift @sorted;
                @to_delete = @sorted;
            }
            $pruned +=
              _delete_published_entries( \@to_delete, $pub_dir, $verbose,
                $dryrun );
        }
    }

    return $pruned;
}

# Re-parse a source file just to learn its current published filename, for
# prune's duplicate-resolution.  Returns undef when the source is a note,
# unreadable, or unparseable -- callers must treat that as "no match".
sub _current_published_filename {
    my ( $source_file, $config ) = @_;
    return undef unless defined $source_file && -e $source_file;
    return undef unless $source_file =~ /\.(?:md|markdown)$/i;
    my $post = eval {
        require Burbleboy::Model::Post;
        Burbleboy::Model::Post::parse_post( $source_file, $config );
    };
    return undef if $@ || !$post;
    return $post->{ published_filename };
}

sub republish_source {
    my ( $source_path, $config, $tt, $opts ) = @_;
    $opts ||= {};

    die "Source file not found: $source_path" unless -e $source_path;

    my $kind = _detect_source_kind( $source_path, $config );

    if ( $kind eq 'post' ) {
        require Burbleboy::Model::Post;
        my $post = Burbleboy::Model::Post::parse_post( $source_path, $config );
        if ( defined $post->{ publish_at } && !ref $post->{ publish_at } ) {
            die "Post '$source_path' is marked as a draft (publish_at: draft), cannot republish now\n";
        }
        if ( is_held( $post->{ publish_at } ) ) {
            die "Post '$source_path' is scheduled for future publish_at, cannot republish now\n";
        }
        publish_post( $source_path, $config, $tt );
        say "Republished post: $source_path" if $opts->{ verbose };
    }
    else {
        publish_note( $source_path, $config, $tt );
        say "Republished note: $source_path" if $opts->{ verbose };
    }

    publish_site_css( $config, $tt );
    publish_site_js( $config, $tt );
    regenerate_aggregates( $config, $tt );

    return 1;
}

sub unpublish_source {
    my ( $source_path, $config, $tt, $opts ) = @_;
    $opts ||= {};

    die "Source file not found: $source_path" unless -e $source_path;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';
    my $meta_dir = "$pub_dir/_burbleboy";

    # 1. Find what this source produced.
    my @entries = _find_meta_for_source( $meta_dir, $source_path );

    # 2. Resolve the destination and check for a collision BEFORE any
    #    deletion, so a collision leaves the published site untouched.
    my $source_dir = $config->{ source_directory } || $config->{ path } || '.';
    my $unpub_dir  = "$source_dir/_unpublished";
    my $basename   = basename( $source_path );
    my $dest       = "$unpub_dir/$basename";
    die "Cannot unpublish: $dest already exists; move or remove it first\n"
        if -e $dest;

    # 3. Dryrun: report and stop (no deletions, no move, no aggregates).
    if ( $opts->{ dryrun } ) {
        if (@entries) {
            for my $e (@entries) {
                say "(dryrun) Would unpublish: "
                    . ( $e->[1]{ title } || $e->[1]{ published_filename } );
            }
            say "(dryrun) Would move source to $dest and "
              . "regenerate aggregates.";
        }
        else {
            say "(dryrun) No published artifacts found for $source_path; "
              . "would still move it to $dest.";
        }
        return 0;    # nothing done
    }

    # 4. Delete published artifacts (HTML + meta) for every match.
    #    (Also covers rename history: multiple metas for one source.)
    my $deleted = _delete_published_entries(
        \@entries, $pub_dir, $opts->{ verbose }, 0 );

    # 5. Move the source aside.
    mkdir $unpub_dir unless -d $unpub_dir;
    die "Cannot create $unpub_dir: $!" unless -d $unpub_dir;

    # rename() within the same filesystem preserves the file; on failure
    # (cross-device) fall back to copy + unlink, verifying the copy.
    unless ( rename $source_path, $dest ) {
        # cross-device fallback: File::Copy + verify size, then unlink
        require File::Copy;
        File::Copy::copy( $source_path, $dest )
            or die "Cannot move $source_path to $dest: $!\n";
        ( stat $dest )[ 7 ] == ( stat $source_path )[ 7 ]
            or die "Copy verification failed for $dest\n";
        unlink $source_path or die "Cannot remove original $source_path: $!\n";
    }

    say "Unpublished: $basename"
        . ( $deleted ? " (removed $deleted published file(s))" : "" )
        . " -> $dest"
        if $opts->{ verbose };

    # 6. Rebuild every aggregate from remaining meta.
    regenerate_aggregates( $config, $tt );

    return 1;
}

sub regenerate_aggregates {
    my ( $config, $tt ) = @_;

    my $pub_dir =
           $config->{ publication_directory }
        || $config->{ publication_path }
        || '.';

    my $all_posts = read_all_meta( $config, 'post' );
    fill_body_for_top_n( $all_posts, $pub_dir,
        $config->{ show_max_posts } || 5 );
    publish_front_page( $config, $tt, $all_posts );
    publish_archive_page( $config, $tt, $all_posts );
    fill_body_for_posts( $all_posts, $pub_dir );
    publish_atom_feed( $config, $tt, $all_posts );
    publish_json_feed( $config, $tt, $all_posts );

    my $all_notes = read_all_meta( $config, 'note' );
    fill_body_for_posts( $all_notes, $pub_dir );
    publish_notes_roll( $config, $tt, $all_notes );
    publish_notes_json( $config, $tt, $all_notes );

    publish_tags_index( $config, $tt, $all_posts, $all_notes );
}

1;
