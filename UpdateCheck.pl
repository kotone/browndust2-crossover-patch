use strict;
use warnings;
use utf8;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use IO::Select;
use Time::HiRes ();

# Only inspect local version metadata. Do not read account data or contact a server.
sub client_version {
    my ($data)=@_;
    my $file="$data/globalgamemanagers";
    return unless -f $file && !-l $file;
    open my $fh,'<:raw',$file or return;
    read($fh,my $header,65536) or return;
    my %found;
    while ($header =~ /([\x05-\x0e])\0\0\0([0-9]{1,3}\.[0-9]{1,4}\.[0-9]{1,5})(?![0-9.])/g) {
        $found{$2}=1 if ord($1)==length($2);
    }
    return keys(%found)==1 ? (keys %found)[0] : undef;
}

sub drive_root {
    my ($data)=@_;
    my $real=abs_path($data) // return;
    return $real =~ m{\A(.*/drive_c)/} ? $1 : undef;
}

# Compare timestamps only. The launcher may also have been closed without updating.
sub launcher_ahead {
    my ($data)=@_;
    my $drive=drive_root($data) // return;
    my $logs="$drive/ProgramData/Neowiz/BrownDust2Starter/Log";
    opendir my $dh,$logs or return;
    my $last=0;
    for my $name (readdir $dh) {
        next unless $name =~ /\Astarter-[0-9]{8}_[0-9]{6}\.log\z/i;
        my $time=(stat "$logs/$name")[9] // 0;
        $last=$time if $time>$last;
    }
    my $played=(stat "$drive/users/crossover/AppData/LocalLow/Gamfs/BrownDust II/Player.log")[9] // 0;
    return $last>$played;
}

# Limit matches to this bottle when lsof can identify it. Never terminate processes.
sub busy_reason {
    my ($data)=@_;
    my $drive=drive_root($data) // return;
    my $unknown='无法确认游戏进程状态';
    open my $ps,'-|','/bin/ps','-U',"$<",'-o','pid=,comm=' or return $unknown;
    my @pids;
    while (<$ps>) {
        push @pids,$1 if /^\s*(\d+)\s+(?:.*[\\\/])?(?:BrownDust2Starter\.exe|BrownDust II\.exe|Vuplex WebView\.vuplex)\s*$/i;
    }
    close $ps or return $unknown;
    for my $pid (@pids) {
        open my $files,'-|','/usr/sbin/lsof','-nP','-a','-p',$pid,'-d','cwd,txt','-Fn' or return $unknown;
        my ($mine,$other);
        while (<$files>) {
            next unless /^n(.*\/drive_c)\//;
            if ($1 eq $drive) { $mine=1 } else { $other=1 }
        }
        close $files;
        return '游戏、启动器或登录窗口仍在运行' if $mine;
        return $unknown unless $other;
    }
    return;
}

sub update_stamp {
    my ($data,$targets)=@_;
    my $base=dirname($data);
    my @files=("$base/BrownDust II.exe","$data/globalgamemanagers",@$targets);
    if (opendir my $dh,$base) {
        push @files,map { "$base/$_" } sort grep { /\A\d+\.tied\.dat\z/ } readdir $dh;
    }
    return join "\n", map {
        my @s=Time::HiRes::lstat($_);
        join ':',$_,(@s ? @s[0,1,2,7,9,10] : '-')
    } @files;
}

sub check_idle {
    my ($data,$files,$stamp)=@_;
    my $reason=busy_reason($data);
    die "$reason。请等更新完成，退出游戏和启动器后再试。\n" if $reason;
    die "检查后游戏文件发生变化，已停止写入。请等更新结束后重新运行脚本。\n"
        if update_stamp($data,$files) ne $stamp;
}

# One foreground observation window. Never install or launch anything here.
sub watch_launch {
    my ($data,$files,$stamp,$seconds)=@_;
    my $input=IO::Select->new(\*STDIN);
    print "\n现在可用原快捷入口启动游戏。请保持此窗口打开，最多观察 5 分钟。\n";
    print "按回车可提前结束检测。关闭窗口后不会继续监测。\n";
    my $end=time+$seconds;
    while (time<$end) {
        if (update_stamp($data,$files) ne $stamp) {
            print "\a\n检测到客户端文件变化，启动器可能正在更新，原补丁可能已被覆盖。\n";
            print "请等更新完成。如果能正常进游戏就无需操作。若仍闪退，请退出启动器并重新运行「安装补丁.command」。\n";
            return 'changed';
        }
        if ($input->can_read(1)) {
            scalar <STDIN>;
            return 'closed';
        }
    }
    print "观察结束，期间未检测到客户端文件变化。\n";
    return 'timeout';
}
1;
