; REQUIRES: x86
; RUN: llc -mtriple=x86_64-linux-gnu -function-sections -addrsig -filetype=obj %s -o %t.o
; RUN: ld.lld --icf=all --gc-sections -z start-stop-gc --emit-relocs -e native -u native2 -u managed %t.o -o %t.all
; RUN: llvm-readelf -S -r -s %t.all | FileCheck %s
; RUN: ld.lld --icf=safe --gc-sections -z start-stop-gc --emit-relocs -e native -u native2 -u managed %t.o -o %t.safe
; RUN: llvm-readelf -S -r -s %t.safe | FileCheck %s

; All three functions are a single ret. Only the native pair may fold.
; Check both words of the surviving entry against the managed PC and method.
; CHECK:      cjmeta_funcmap3 PROGBITS [[#%x,MAP:]] {{[0-9a-f]+}} 000008 00 AL [[#TEXT:]]
; CHECK:      Relocation section '.relacjmeta_funcmap3'
; CHECK-NEXT: Offset
; CHECK-NEXT: [[#%.16x,MAP]] {{.*}} R_X86_64_PC32 [[#%x,BASE:]] .text + 1
; CHECK-NEXT: [[#%.16x,MAP+4]] {{.*}} R_X86_64_PC32 {{.*}} cjmeta_methodinfo + 4
; CHECK-DAG:  [[#%.16x,BASE]] 1 FUNC GLOBAL DEFAULT [[#TEXT]] native{{$}}
; CHECK-DAG:  [[#%.16x,BASE]] 1 FUNC GLOBAL DEFAULT [[#TEXT]] native2
; CHECK-DAG:  [[#%.16x,BASE+1]] 1 FUNC GLOBAL DEFAULT [[#TEXT]] managed

define void @native() { ret void }
define void @native2() { ret void }
define void @managed() "cj_fast_call" gc "cangjie" { ret void }

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}
