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
my ($game_data, $check_only, $restore_mode);
GetOptions('game-data=s' => \$game_data, 'check' => \$check_only, 'restore' => \$restore_mode) or exit 1;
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
    my ($backup, $pending) = @_;
    my (@staged, @installed);
    my $ok = eval {
        for my $item (@$pending) {
            my ($record, $path) = @$item;
            my $old = read_bytes($path);
            die "原文件在检查后发生变化。\n" unless sha256_hex($old) eq $record->{original_sha256};
            my $result = build_image($old, $record->{operations});
            die "补丁生成结果的校验值不匹配。\n" unless sha256_hex($result) eq $record->{patched_sha256};
            my $saving = "$backup/$record->{target}";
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
    print "原文件已备份：", display_path($backup), "\n";
}

sub restore {
    my ($backup, $pending) = @_;
    my @staged;
    my $ok = eval {
        # Verify every saved original and stage its contents before changing
        # any installed file. Keep the saved originals for later use.
        for my $item (@$pending) {
            my ($record, $path) = @$item;
            my $saving = "$backup/$record->{target}";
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

my $ok = eval {
    my $manifest = decode_json(read_bytes("$RealBin/patches.json"));
    die "补丁版本号无效。\n" unless $manifest->{version} =~ /\A[0-9]+\.[0-9]+\.[0-9]+\z/;
    my $action = $restore_mode ? "回退补丁" : "安装补丁";
    print "Brown Dust II $manifest->{version} CrossOver $action\n\n";
    $game_data //= choose_game();
    my $backup = "$game_data/.bd2-$manifest->{version}-patch-originals";
    print "目标：", display_path($game_data), "\n\n";
    my (@pending, $mismatch);
    for my $record (@{$manifest->{modules}}) {
        my $path = "$game_data/$record->{target}";
        my $status;
        if (!-f $path || -l $path) {
            $status = '找不到常规文件';
            $mismatch = 1;
        } else {
            my $hash = file_hash($path);
            if ($hash eq $record->{patched_sha256}) {
                $status = $restore_mode ? '已打补丁，可回退' : '已打补丁';
                push @pending, [$record, $path] if $restore_mode;
            } elsif ($hash eq $record->{original_sha256}) {
                $status = '原版匹配';
                push @pending, [$record, $path] unless $restore_mode;
            } else {
                $status = '版本不匹配';
                $mismatch = 1;
            }
        }
        print "$status  $record->{target}\n";
    }
    die "\n版本校验未通过，没有修改任何游戏文件。\n" if $mismatch;
    if (!@pending) {
        print $restore_mode ? "\n四个文件均为原版，无需回退。\n" : "\n这四个补丁都已安装。\n";
    } elsif ($check_only) {
        print "\n检查完成，未修改游戏文件。\n";
    } else {
        print "\n请先退出游戏，并在 CrossOver 结束对应容器里的游戏进程。\n";
        my $answer = response("确认游戏已退出并${action}？输入 Y 后按回车，其他输入取消：");
        if ($answer =~ /^y$/i) {
            if ($restore_mode) {
                restore($backup, \@pending);
            } else {
                install($backup, \@pending);
                print "接下来在 CrossOver 将该容器的图形选为 DXMT，再正常启动游戏。\n";
            }
        } else {
            print "已取消${action}，未修改游戏文件。\n";
        }
    }
    1;
};
print STDERR $@ unless $ok;
if ($interactive) {
    print "\n按回车关闭此窗口。";
    scalar <STDIN>;
}
exit($ok ? 0 : 1);
