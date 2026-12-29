#!/usr/bin/perl
use strict;
use warnings;
use utf8;
use Digest::SHA qw(sha256_hex);
use Encode qw(decode);
use File::Basename qw(basename dirname);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempfile);
use FindBin qw($RealBin);
use Getopt::Long qw(GetOptions);
use IO::Handle;
use JSON::PP qw(decode_json);
use MIME::Base64 qw(decode_base64);
use Text::ParseWords qw(shellwords);

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';
$| = 1;
require "$RealBin/Managed.pl";
require "$RealBin/UpdateCheck.pl";
my $startup_only;
my ($game_data, $check_only, $restore_mode);
GetOptions('startup-only' => \$startup_only, 'game-data=s' => \$game_data, 'check' => \$check_only, 'restore' => \$restore_mode) or exit 1;
my $interactive = -t STDIN && !$check_only;

sub display_path {
    return decode('UTF-8', $_[0]);
}

sub read_bytes {
    my ($path) = @_;
    open my $handle, '<:raw', $path or die "无法读取 " . display_path($path) . ": $!\n";
    local $/;
    return <$handle> // '';
}

sub file_hash {
    my ($path) = @_;
    open my $handle, '<:raw', $path or die "无法读取 " . display_path($path) . ": $!\n";
    return Digest::SHA->new(256)->addfile($handle)->hexdigest;
}

sub response {
    my ($prompt) = @_;
    print $prompt;
    my $line = <STDIN>;
    die "已取消。\n" unless defined $line;
    chomp $line;
    return $line;
}

sub choose_game {
    my $bottles = File::Spec->catdir($ENV{HOME}, 'Library', 'Application Support', 'CrossOver', 'Bottles');
    my @installations;
    if (opendir my $dir, $bottles) {
        for my $name (sort readdir $dir) {
            next if $name =~ /^\./;
            my $data = File::Spec->catdir(
                $bottles, $name, 'drive_c', 'Neowiz', 'Browndust2',
                'BrownDust2_10000002', 'BrownDust II_Data',
            );
            push @installations, [$name, $data] if -f "$data/Managed/Assembly-CSharp.dll";
        }
    }
    if (@installations) {
        print "找到以下 CrossOver 安装：\n";
        for my $index (0 .. $#installations) {
            print "  ", $index + 1, ". ", display_path($installations[$index][0]), "\n";
        }
    } else {
        print "默认 CrossOver 目录里没有找到游戏。\n";
    }
    my $choice = @installations == 1 ? '按回车选择 1；输入 M 手动选择；输入 Q 退出：'
              : @installations > 1 ? '输入容器编号，或输入 M 手动选择、Q 退出：'
              : '按回车手动选择，或输入 Q 退出：';
    my $answer = response($choice);
    return $installations[0][1] if $answer eq '' && @installations == 1;
    if ($answer =~ /^\d+$/ && $answer >= 1 && $answer <= @installations) {
        return $installations[$answer - 1][1];
    }
    die "已取消。\n" if $answer =~ /^q$/i;
    die "选项无效，请重新打开脚本。\n" if $answer !~ /^m?$/i;
    my $path = response("从访达拖入 BrownDust II_Data 文件夹，再按回车：");
    $path =~ s/^\s+|\s+$//g;
    if (!-d $path) {
        my @words = shellwords($path);
        $path = $words[0] if @words == 1;
    }
    $path =~ s{^~(?=/|$)}{$ENV{HOME}};
    die "找不到这个文件夹。请重新打开脚本选择。\n" unless -d $path;
    return $path;
}

sub build_image {
    my ($input, $operations) = @_;
    my $output = '';
    for my $op (@$operations) {
        if (exists $op->{copy}) {
            my ($offset, $length) = @{$op->{copy}};
            die "补丁数据超出原文件范围。\n"
                if $offset < 0 || $length <= 0 || $offset + $length > length $input;
            $output .= substr($input, $offset, $length);
        } else {
            $output .= decode_base64($op->{data});
        }
    }
    return $output;
}

sub install {
    my ($backup, $pending, $guard) = @_;
    my (@staged, @installed);
    my $ok = eval {
        for my $item (@$pending) {
            my ($record, $path) = @$item;
            my $old = read_bytes($path);
            die "原文件在检查后发生变化。\n" unless sha256_hex($old) eq $record->{original_sha256};
            my $result = $record->{dynamic} ? managed($old) : build_image($old, $record->{operations});
            die "补丁生成结果的校验值不匹配。\n" unless sha256_hex($result) eq $record->{patched_sha256};
            my $saving = $record->{saving} // "$backup/$record->{target}";
            die "备份路径异常。\n" if -l $saving;
            make_path(dirname($saving));
            if (!-e $saving) {
                copy($path, $saving) or die "无法备份原文件: $!\n";
                chmod((stat $path)[2] & 07777, $saving) or die "无法保存文件权限: $!\n";
            }
            die "原文件备份的校验值不匹配。\n" unless file_hash($saving) eq $record->{original_sha256};
            my ($fh, $temp) = tempfile('.bd2-patch-XXXXXX', DIR => dirname($path));
            push @staged, [$record, $path, $temp, $saving];
            binmode $fh, ':raw';
            print {$fh} $result or die "无法写入补丁文件: $!\n";
            close $fh or die "无法关闭补丁文件: $!\n";
            chmod((stat $path)[2] & 07777, $temp) or die "无法保存文件权限: $!\n";
        }
        $guard->();
        for my $item (@staged) {
            my ($record, $path, $temp) = @$item;
            die "游戏文件在安装前发生变化。\n" unless file_hash($path) eq $record->{original_sha256};
            rename($temp, $path) or die "无法安装补丁: $!\n";
            push @installed, $item;
        }
        for my $item (@installed) {
            my ($record, $path) = @$item;
            die "安装后的校验失败。\n" unless file_hash($path) eq $record->{patched_sha256};
        }
        1;
    };
    my $problem = $@;
    if (!$ok) {
        for my $item (reverse @installed) {
            my ($record, $path, undef, $saving) = @$item;
            if (file_hash($path) eq $record->{patched_sha256}) {
                copy($saving, $path) or warn "无法回退，请用备份还原： " . display_path($saving) . "\n";
            } else {
                warn "文件在安装时被外部改动，请检查备份： " . display_path($saving) . "\n";
            }
        }
    }
    unlink map { $_->[2] } @staged;
    die $problem unless $ok;
    print "安装完成，已校验 ", scalar(@installed), " 个文件。\n";
    print "已备份 ",display_path($_->[3]),"\n" for @installed;
}

sub restore {
    my ($backup, $pending, $guard) = @_;
    my @staged;
    my $ok = eval {
        # Verify every saved original and stage its contents before changing
        # any installed file. Keep the saved originals for later use.
        for my $item (@$pending) {
            my ($record, $path) = @$item;
            my $saving = $record->{saving} // "$backup/$record->{target}";
            die "备份路径异常。\n" if -l $saving;
            die "找不到原文件备份：$record->{target}\n" unless -f $saving && !-l $saving;
            my $original = read_bytes($saving);
            die "原文件备份校验失败：$record->{target}\n"
                unless sha256_hex($original) eq $record->{original_sha256};
            my ($fh, $temp) = tempfile('.bd2-restore-XXXXXX', DIR => dirname($path));
            push @staged, [$record, $path, $temp];
            binmode $fh, ':raw';
            print {$fh} $original or die "无法写入回退文件: $!\n";
            close $fh or die "无法关闭回退文件: $!\n";
            chmod((stat $path)[2] & 07777, $temp) or die "无法设置回退文件权限: $!\n";
        }
        for my $item (@staged) {
            my ($record, $path) = @$item;
            die "游戏文件在回退前发生变化：$record->{target}\n"
                unless file_hash($path) eq $record->{patched_sha256};
        }
        $guard->();
        for my $item (@staged) {
            my ($record, $path, $temp) = @$item;
            die "游戏文件在回退时发生变化：$record->{target}\n"
                unless file_hash($path) eq $record->{patched_sha256};
            rename($temp, $path) or die "无法恢复原文件: $!\n";
            die "回退后的校验失败：$record->{target}\n"
                unless file_hash($path) eq $record->{original_sha256};
        }
        1;
    };
    my $problem = $@;
    unlink map { $_->[2] } @staged;
    die $problem unless $ok;
    print "回退完成，恢复并校验了 ", scalar(@staged), " 个原文件。\n";
}


sub adaptive {
    my ($rec,$path,$hash)=@_;
    my $root="$game_data/.bd2-managed-originals";
    my $known='b709bfe595baa1423ddf15e06b93100744e10ccf901e77bf01e34ce6307b7837';
    my $expected='aec1b2ff25aebf18b2a0bc90b5b468bb9dccb51bf31ab883941e34ec616c4a0f';
    die "备份目录异常。\n" if -l $root;
    if ($hash eq $known || $hash eq $expected) {
        $rec->{original_sha256}=$known;
        $rec->{patched_sha256}=$expected;
        $rec->{dynamic}=1;
        print "识别到 2.41.12 程序集。\n";
        return '2.41.12';
    }
    my $orig=$hash;
    my $source=$path;
    if (-d $root) {
        opendir my $dh,$root or die "无法打开备份目录。\n";
        my @matches=grep { /\A[0-9a-f]{64}-$hash\.dll\z/ } readdir $dh;
        die "存在多个备份。\n" if @matches>1;
        if (@matches) {
            $orig=substr($matches[0],0,64);
            $source="$root/$matches[0]";
            die "原件校验失败。\n" unless !-l $source && -f $source && file_hash($source) eq $orig;
        }
    }
    my $input=read_bytes($source);
    my $image=eval { managed($input) };
    if ($@) {
        # Only an unsupported input is optional. Never ignore a broken backup.
        die $@ if $source ne $path;
        return undef;
    }
    my $patched=sha256_hex($image);
    die "生成结果异常。\n" if $orig eq $known ||
        ($source ne $path && $patched ne $hash);
    $rec->{original_sha256}=$orig;
    $rec->{patched_sha256}=$patched;
    $rec->{dynamic}=1;
    $rec->{saving}="$root/$orig-$patched.dll";
    if ($orig eq 'a7041e00131cbb213ead8193d9fddff15a5b79e7b2bccb4c16588fc9e481c9ba') {
        die "2.41.13 补丁结果异常。\n"
            unless $patched eq 'd9edde8ef5a8a6ae375f155146d08cd7cfb95b641540be5807e0124bdca15ec5';
        print "识别到 2.41.13 程序集。\n";
    } else {
        print "结构匹配，但此构建未经实机验证。原件 SHA-256 $orig\n";
    }
    return undef;
}

sub check_path {
    my ($path)=@_;
    my $dir=dirname($path);
    while ($dir ne $game_data) {
        die "目录路径异常。\n" if -l $dir || dirname($dir) eq $dir;
        $dir=dirname($dir);
    }
    die "文件路径异常：".display_path($path)."\n" if -l $path || (-e $path && !-f $path);
}

sub prepare_backup {
    my ($rec,$backup)=@_;
    my $target=$rec->{target};
    my $saved=$rec->{saving} // "$backup/$target";
    check_path($saved);
    if ($restore_mode && !-e $saved) {
        # Original v2.41.12 split backups. Login files may survive a game update.
        my @fallback;
        if ($rec->{dynamic}) {
            push @fallback, "$game_data/.bd2-managed-originals/$rec->{original_sha256}-$rec->{patched_sha256}.dll";
        } elsif ($target ne 'Managed/Assembly-CSharp.dll') {
            @fallback=map { "$game_data/.bd2-$_-patch-originals/$target" } qw(2.40.16 2.41.12);
        }
        for my $candidate (@fallback) {
            check_path($candidate);
            next unless -e $candidate;
            $saved=$candidate;
            last;
        }
    }
    if ($restore_mode || -e $saved) {
        die "备份缺失或校验失败：$target\n"
            unless -f $saved && file_hash($saved) eq $rec->{original_sha256};
    }
    $rec->{saving}=$saved;
}

my $skipped=0;
my $watch_result;
my $ok = eval {
    my $manifest=decode_json(read_bytes("$RealBin/patches.json"));
    my $version=$manifest->{version};
    die "清单版本无效。\n" unless $version =~ /\A[0-9]+\.[0-9]+\.[0-9]+\z/;
    my $action=$restore_mode ? '回退补丁' : '安装补丁';
    print "Brown Dust II CrossOver $action\n\n";
    $game_data //= choose_game();
    $game_data=File::Spec->canonpath(File::Spec->rel2abs($game_data));
    die "请选择游戏的 BrownDust II_Data 目录。\n"
        unless -d "$game_data/Managed" && !-l $game_data;
    print "目标：", display_path($game_data), "\n\n";
    my $client=client_version($game_data) // '未知';
    print "本机客户端版本：$client（仅检查本地文件）\n";
    my $busy=busy_reason($game_data);
    print "提示：$busy。退出前请先等更新完成。\n" if $busy;
    if (!$restore_mode) {
        if (launcher_ahead($game_data)) {
            print "注意：最近一次启动器运行后，未发现更新的游戏日志。游戏可能尚未完成更新。\n";
        }
        print "请先用原启动器完成本次更新，再退出游戏和启动器。先安装补丁再更新可能被覆盖。\n\n";
    }
    my @targets=map { "$game_data/$_->{target}" } @{$manifest->{modules}};
    my $before=update_stamp($game_data,\@targets);
    my $guard=sub { check_idle($game_data,\@targets,$before) };
    my (@pending,@patched);
    my $observe=0;
    my $assembly='Managed/Assembly-CSharp.dll';
    my %seen;
    for my $rec (@{$manifest->{modules}}) {
        my $target=$rec->{target};
        die "清单路径无效或重复。\n" unless $target =~ m{\A(?:Managed|Plugins)/(?:[\w .-]+/)*[\w .-]+\z}
            && $target !~ m{(?:^|/)\.\.?(?:/|$)} && !$seen{$target}++;
        my $startup=$target eq $assembly;
        next if $startup_only && !$startup;
        my $path="$game_data/$target";
        check_path($path);
        my $label=($startup ? '启动与缓存' : '登录窗口').' · '.basename($target);
        if (!-f $path) {
            print "跳过（缺少文件）  $label\n";
            ++$skipped;
            next;
        }
        my $hash=file_hash($path);
        if ($startup && $hash ne $rec->{original_sha256} && $hash ne $rec->{patched_sha256}) {
            $version=adaptive($rec,$path,$hash) // $version;
        }
        my $patched=$hash eq $rec->{patched_sha256};
        push @patched,[$rec,$path] if $patched;
        if (!$patched && $hash ne $rec->{original_sha256}) {
            print "跳过（不兼容）  $label\n";
            ++$skipped;
        } elsif ($restore_mode ? $patched : !$patched) {
            print ($restore_mode ? "待回退  $label\n" : "待安装  $label\n");
            push @pending,[$rec,$path];
        } else {
            print ($patched ? "已安装  $label\n" : "已是原版  $label\n");
        }
    }
    die "清单缺少游戏程序集。\n" unless $seen{$assembly};
    my $backup="$game_data/.bd2-$version-patch-originals";
    prepare_backup($_->[0],$backup) for @pending;
    if ($skipped) {
        print "\n已跳过 $skipped 个文件，相关功能可能仍有问题。请检查游戏文件和补丁更新。\n";
    }
    die "检查时客户端文件发生变化，请等更新完成后重新检查。\n"
        if update_stamp($game_data,\@targets) ne $before;
    if (!@pending) {
        $observe=@patched && !$busy;
        print $skipped ? "\n没有可处理的文件，未修改游戏文件。\n"
            : $restore_mode ? "\n所选文件均为原版，无需回退。\n" : "\n所选补丁都已安装（仅限当前文件）。若启动器随后更新游戏，旧问题复发时请重新检查。\n";
    } elsif ($check_only) {
        print "\n检查完成，未修改游戏文件。\n";
    } else {
        $guard->();
        print "\n本次只处理上面标为待",($restore_mode ? '回退' : '安装'),"的 ",scalar(@pending)," 个文件。\n";
        print "请先退出游戏和启动器，并在 CrossOver 结束对应容器里的应用。\n";
        my $answer=response("确认已退出并$action？输入 Y 后按回车，其他输入取消：");
        if ($answer =~ /^y$/i) {
            $guard->();
            if ($restore_mode) {
                restore($backup, \@pending, $guard);
            } else {
                install($backup, \@pending, $guard);
                push @patched,@pending;
                $observe=1;
            }
            print "仍有 $skipped 个文件未处理，请查看上面的跳过原因。\n" if $skipped;
        } else {
            print "已取消${action}，未修改游戏文件。\n";
        }
    }
    if ($interactive && !$restore_mode && $observe) {
        my $stamp=@pending ? update_stamp($game_data,\@targets) : $before;
        for my $item (@patched) {
            die "检测到客户端文件变化，请等更新完成后重新检查。\n"
                unless -f $item->[1] && file_hash($item->[1]) eq $item->[0]{patched_sha256};
        }
        $watch_result=watch_launch($game_data,\@targets,$stamp,300);
    }
    1;
};
print STDERR $@ unless $ok;
if ($interactive && ($watch_result // "") ne "closed") {
    print "\n按回车关闭此窗口。";
    scalar <STDIN>;
}
exit($ok ? (($watch_result // "") eq "changed" ? 3 : $skipped ? 2 : 0) : 1);
