use strict;
use warnings;
use utf8;
# Only support the unsigned, three-section Unity PE32 layout.
sub managed {
    my $a = shift;
    my $u = sub { unpack 'V',substr($a,$_[0],4) };
    my $put = sub { substr($a,$_[0],4)=pack('V',$_[1]) };
    my $unsupported = "无法确认程序集结构，停止操作。\n";
    die $unsupported unless length($a)>8192 && substr($a,0,2) eq 'MZ' &&
        $u->(60)==128 && $u->(128)==17744 && $u->(132)==0x3014c &&
        $u->(184)==8192 && $u->(188)==512 && !$u->(280) && !$u->(136+4) &&
        $u->(536)==1 && !$u->(552) && $u->(360)==8200 &&
        substr($a,376,6) eq ".text\0" && substr($a,416,6) eq ".rsrc\0" &&
        substr($a,456,7) eq ".reloc\0" && $u->(388)==8192 && $u->(396)==512;
    my ($size,$raw,$rs,$rel)=map {$u->($_)} (384,392,436,476);
    die $unsupported unless $size <= $raw && $raw%512==0 && $rs==512+$raw &&
        $rel==$rs+$u->(432) && $rel+$u->(472)==length($a) && $u->(156)==$raw &&
        substr($a,512+$size,$raw-$size) !~ /[^\0]/;
    # ECMA-335 metadata. Reject unfamiliar stream or index widths.
    my $m=$u->(528)-7680;
    die $unsupported unless $m>512 && $m+128<$rs && substr($a,$m,4) eq 'BSJB' &&
        substr($a,$m+40,3) eq "#~\0" && substr($a,$m+52,9) eq "#Strings\0" &&
        substr($a,$m+100,6) eq "#Blob\0";
    my ($t,$s,$b)=map {$m+$u->($m+$_)} (32,44,92);
    die $unsupported unless $m<$t && $t<$s && $s<$b && $b<$rs &&
        ord(substr($a,$t+6,1))==5 && index($a,"Assembly-CSharp.dll\0",$s)>=0;
    my $mask=unpack 'Q<',substr($a,$t+8,8);
    my $p=$t+24;
    my @n=map { if (($mask>>$_)&1) { $p+=4; $u->($p-4) } else {0} } 0..44;
    die $unsupported unless !($mask>>45) && $n[0]==1 && !$n[3] && !$n[5] && !$n[7] &&
        $n[2]>=16384 && $n[2]<65536 && $n[1]<16384 && $n[26]<16384 &&
        $n[35]<16384 && $n[4]>=65536 && $n[6]>=65536 && $n[8]>=65536;
    my $ref=$p+12;
    my $methods=$ref+10*$n[1]+24*$n[2]+10*$n[4];
    my $members=$methods+20*$n[6]+8*$n[8]+6*$n[9];
    die $unsupported if $members+12*$n[10]>$s;
    my $name=sub {
        my $i=$s+$u->($_[0]);
        die $unsupported if $i>=$b;
        return substr($a,$i,index($a,"\0",$i)-$i);
    };
    my %io;
    for my $i (1..$n[1]){
        my $row=$ref+10*($i-1);
        $io{$i*8+1}=$name->($row+2) if $name->($row+6) eq 'System.IO';
    }
    my %tokens;
    for my $i (1..$n[10]){
        my $row=$members+12*($i-1);
        my $class=$io{$u->($row)} or next;
        my $x=$b+$u->($row+8);
        die $unsupported if $x>=$rs;
        my $sig=unpack 'H*',substr($a,$x,1+ord(substr($a,$x,1)));
        push @{$tokens{join '/', $class,$name->($row+4),$sig}},pack('V',0x0a000000+$i);
    }
    my $tok=sub {
        my $list=$tokens{$_[0]};
        die "无法唯一识别 System.IO/$_[0]\n" unless $list && @$list==1;
        return $list->[0];
    };
    my ($exists,$delete,$stream,$dir,$remove,$parent,$leaf,$files,$all,$ctor,$dirs)=map {$tok->($_)} qw(
        File/Exists/040001020e File/Delete/040001010e FileStream/.ctor/0a2003010e1184e91184ed
        Directory/Exists/040001020e Directory/Delete/050002010e02 Path/GetDirectoryName/0400010e0e
        Path/GetFileName/0400010e0e Directory/GetFiles/0600021d0e0e0e Directory/GetFiles/0500011d0e0e
        DirectoryInfo/.ctor/042001010e DirectoryInfo/GetDirectories/0620001d128519
    );
    my $find=sub {
        my ($pattern,$off,$flags,$sig)=@_;
        my @hits;
        while ($a =~ /$pattern/g) { push @hits,$-[0]-$off }
        die "缓存方法特征不唯一或已变化 ($off)。\n" unless @hits==1;
        my $o=$hits[0];
        die $unsupported unless $o>=592 && $o+400<$m;
        my $needle=pack('VV',$o+7680,$flags<<16);
        my $row=index($a,$needle,$methods);
        die $unsupported if $row<$methods || $row>=$methods+20*$n[6] || ($row-$methods)%20 ||
            substr($a,$b+$u->($row+12),length($sig)/2) ne pack('H*',$sig);
        return ($o,$row);
    };
    my ($db)=$find->(qr/\x07\x7b(...\x04)\x7b(...\x04)\x28\Q$exists\E\x2c\x2f\x28...\x0a\x07\x7b\1\x7c...\x04\x7b...\x04\x72...\x70\x6f...\x06\x07\x7b\1\x7b\2\x28\Q$delete\E\x07\x7b\1\x7b\2\x1a\x18\x73\Q$stream\E/s,257,0x1e1,'03200001');
    die $unsupported unless substr($a,$db,8) eq pack('H*','1b300400a9030000');
    my ($audio,$ar)=$find->(qr/\x13\x30\x06\x00\x3b\x00\x00\x00...\x11\x28...\x06\x72...\x70\x72...\x70\x02\x7e...\x04\x17\x59\x8c...\x01\x28...\x0a\x28...\x06\x28...\x0a\x0a\x06\x28\Q$exists\E\x2c\x06\x06\x28\Q$delete\E\x2a/s,0,0x96,'040001010e');
    my ($quit,$qr)=$find->(qr/\x62(\x7e...\x04)\x28\Q$dir\E\x2c\x0b\1\x17\x28\Q$remove\E\x2a/s,0,0x96,'03000001');
    die $unsupported unless $ar-$qr==220 && $audio>$quit && $audio-$quit<4096;
    my $load=substr($a,$quit+1,5);
    my $sound=substr($a,$audio,56)."\x06\x28$parent\x06\x28$leaf\x28$files\x8e\x2c\x06\x06\x28$delete\x2a";
    substr($sound,4,4)=pack('V',length($sound)-12);
    my $cleanup="\xde$load\x28$dir\x2c\x2a$load\x28$all\x8e\x2d\x1d$load\x73$ctor\x6f$dirs\x8e\x2d\x0b$load\x16\x28$remove\x2a";
    die $unsupported unless length($cleanup)==56 && length($sound)==83;
    my $start=($size+3)&~3;
    my $end=$start+140;
    die "代码段空间不足。\n" if $end+8192>$u->(428);
    if ($end>$raw) {
        # Keep virtual addresses intact. Move only raw resources and relocations.
        die $unsupported if $u->(300)!=56 || $u->(296)-7680+56>$rs || $u->(296)<8192;
        for my $i (0,28) {
            my $j=$u->(296)-7680+$i;
            die $unsupported if $u->($j+24)+$u->($j+16)>$rs;
        }
        substr($a,$rs,0)="\0"x512;
        for (156,392,436,476) { $put->($_,$u->($_)+512) }
    }
    substr($a,$db+257,65)="\x2b\x3f".("\0"x63);
    substr($a,$db+333,1)="\x18";
    substr($a,512+$start,140)=$sound."\0".$cleanup;
    $put->($ar,8192+$start);
    $put->($qr,8192+$start+84);
    $put->(384,$end);
    return $a;
}
1;
