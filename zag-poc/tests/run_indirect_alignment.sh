#!/usr/bin/env bash
# Independent SysV witness. No prologue may run before sampling RSP.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
compiler=$(realpath "${ZNC:-$here/../znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
printf 'name = "alignment"\nversion = "0"\nedition = "2027"\n' > zag.mod
cat >probe.s <<'ASM'
.text
.macro aligned
    mov %rsp,%rax
    and $15,%rax
    cmp $8,%rax
    jne bad
    mov $1234,%r11
.endm
.global seven
seven:
    aligned
    cmpq $7,8(%rsp)
    jne bad
    mov $41,%eax
    ret
.global eight
eight:
    aligned
    cmpq $7,8(%rsp)
    jne bad
    cmpq $8,16(%rsp)
    jne bad
    mov $42,%eax
    ret
.global cleanup
cleanup:
    aligned
    movq $43,(%rdi)
    ret
bad:
    mov $93,%edi
    mov $60,%eax
    syscall
.section .note.GNU-stack,"",@progbits
ASM
as --64 probe.s -o probe.o
ld -shared probe.o -o libprobe.so
cat >main.zag <<'ZAG'
extern fn dlsym(handle:*u8,name:*u8) *u8 @cabi;
extern fn mmap(addr:*u8,len:i64,prot:i32,flags:i32,fd:i32,offset:i64) *u8 @cabi;
extern fn munmap(addr:*u8,len:i64) i32 @cabi;
fn bind(p:*u8,name:[]u8) void {
    unsafe {
        let i:i32=0;
        while(i<name.len){p[i]=name[i];i=i+1;}
        p[i]=0;
        let addr:*u8=dlsym(null as *u8,p);
        let words:*i64=p as *i64;
        words[0]=addr as i64;
        words[1]=0;
    }
}
fn finish(p:*u8,out:*i64) void {
    unsafe {
        let call:fn(i64)void=p as fn(i64)void;
        call(out as i64);
    }
}
fn work(p:*u8,out:*i64) i32 {
    defer finish(p,out);
    return 44;
}
fn main() i32 {
    unsafe {
        let p:*u8=mmap(null as *u8,4096,3,34,-1,0);
        if((p as i64)==-1){return 1;}
        bind(p,"seven");
        let seven:fn(i64,i64,i64,i64,i64,i64,i64)i64=p as fn(i64,i64,i64,i64,i64,i64,i64)i64;
        if(1+seven(1,2,3,4,5,6,7)!=42){return 2;}
        bind(p,"eight");
        let eight:fn(i64,i64,i64,i64,i64,i64,i64,i64)i64=p as fn(i64,i64,i64,i64,i64,i64,i64,i64)i64;
        if(1+eight(1,2,3,4,5,6,7,8)!=43){return 3;}
        bind(p,"cleanup");
        let n:i64=0;
        if(work(p,&n)!=44||n!=43){return 4;}
        if(munmap(p,4096)!=0){return 5;}
        return 0;
    }
}
ZAG
"$compiler" main.zag --no-zagd --no-foreground-cache --dynamic --needed libdl.so.2 --needed libc.so.6 -o main
LD_PRELOAD="$PWD/libprobe.so" ./main
echo 'PASS SysV indirect call alignment, stack arguments and deferred cleanup'
