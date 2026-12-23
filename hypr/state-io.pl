# Lua's io.open cannot request O_NOFOLLOW, O_NONBLOCK or exclusive creation.
# Work relative to the selected directory so renames stay on one filesystem.
use strict;
use warnings;
use Fcntl qw(O_RDONLY O_NONBLOCK O_NOFOLLOW O_DIRECTORY O_NOCTTY O_WRONLY O_CREAT O_EXCL);

my ($action, $path, $contents) = @ARGV;
my ($dir, $name) = $path =~ m{^(.+)/([^/]+)$}s;
exit 1 unless defined $dir;
sysopen(my $parent, $dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW) or exit 1;
chdir $parent or exit 1;
my $limit = 65536;

sub valid {
    my ($data) = @_;
    return 0 if length($data) > $limit || index($data, "\0") >= 0;
    my @lines = split /\n/, $data, -1;
    pop @lines if @lines && $lines[-1] eq '';
    return @lines <= 1024 && !grep { length > 4096 } @lines;
}

if ($action eq 'read' || $action eq 'first') {
    exit 1 if -l $name || !-f $name;
    sysopen(my $fh, $name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_NOCTTY) or exit 1;
    # Check the opened descriptor too, including after a concurrent replacement.
    exit 1 unless -f $fh && -s $fh <= $limit;
    my $data = '';
    while (1) {
        my $n = sysread($fh, $data, $limit + 1 - length($data), length($data));
        exit 1 unless defined $n && length($data) <= $limit;
        last unless $n;
    }
    close $fh or exit 1;
    exit 1 unless valid($data);
    if ($action eq 'first') {
        print $1 if $data =~ /\A([^\n]*)/;
        exit 0;
    }
    print $data;
} elsif ($action eq 'write') {
    exit 1 unless defined $contents && valid($contents);
    my $tmp = ".orbit-$$-" . int(rand(1_000_000_000));
    sysopen(my $fh, $tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600) or exit 1;
    unless ((print {$fh} $contents) && close($fh) && rename($tmp, $name)) {
        unlink $tmp;
        exit 1;
    }
} else {
    exit 1;
}
# Hyprland can reap the pipe child before Lua calls pclose.
print "\0";
