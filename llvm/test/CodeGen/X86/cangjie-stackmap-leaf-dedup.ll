; REQUIRES: aarch64-registered-target
; RUN: llc -mtriple=x86_64-linux-gnu -filetype=obj < %s | llvm-objdump -h - | FileCheck %s --check-prefix=ELF
; RUN: llc -mtriple=x86_64-apple-macosx11 -filetype=obj < %s | llvm-objdump -h - | FileCheck %s --check-prefix=MACH-X86
; RUN: llc -mtriple=arm64-apple-macosx11 -filetype=obj < %s | llvm-objdump -h - | FileCheck %s --check-prefix=MACH-ARM
; RUN: llc -mtriple=x86_64-pc-windows-msvc -filetype=obj < %s | llvm-objdump -h - | FileCheck %s --check-prefix=COFF
; RUN: llc -mtriple=x86_64-linux-gnu -function-sections -filetype=obj < %s | llvm-objdump -h - | FileCheck %s --check-prefix=SPLIT
; RUN: llc -mtriple=x86_64-linux-gnu -function-sections < %s | FileCheck %s
;
; On x86 the shared leaf header is 3 bytes and each PC-bearing record is 15.
; SPLIT:         cjmeta_stackmap 00000003
; SPLIT-COUNT-2: cjmeta_stackmap 0000000f
; SPLIT-NOT:     cjmeta_stackmap
;
; ELF:      cjmeta_stackmap 00000021
; MACH-X86: __cjstackmap 00000021
; MACH-ARM: __cjstackmap 00000029
; COFF:     .cjsm$m 00000021
;
; CHECK: .section cjmeta_stackmap,"a",@progbits
; CHECK-NEXT: .Lstack_map.shared.0:
; CHECK-COUNT-10: .Lstack_map.leaf{{[0-9]}} = .Lstack_map.shared.0
; CHECK: .section cjmeta_stackmap,"a",@progbits,unique,
; CHECK-NEXT: .Lstack_map.caller0:
; CHECK: .long {{.*}}-caller0
; CHECK: .section cjmeta_stackmap,"a",@progbits,unique,
; CHECK-NEXT: .Lstack_map.caller1:
; CHECK: .long {{.*}}-caller1

declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

define void @leaf0() #0 gc "cangjie" { ret void }
define void @leaf1() #0 gc "cangjie" { ret void }
define void @leaf2() #0 gc "cangjie" { ret void }
define void @leaf3() #0 gc "cangjie" { ret void }
define void @leaf4() #0 gc "cangjie" { ret void }
define void @leaf5() #0 gc "cangjie" { ret void }
define void @leaf6() #0 gc "cangjie" { ret void }
define void @leaf7() #0 gc "cangjie" { ret void }
define void @leaf8() #0 gc "cangjie" { ret void }
define void @leaf9() #0 gc "cangjie" { ret void }

define void @caller0() #1 gc "cangjie" {
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 42, i32 0, ptr elementtype(void ()) @leaf0, i32 0, i32 0, i32 0, i32 0)
  ret void
}

define void @caller1() #1 gc "cangjie" {
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 42, i32 0, ptr elementtype(void ()) @leaf0, i32 0, i32 0, i32 0, i32 0)
  ret void
}

attributes #0 = { nounwind "gc-leaf-function" }
attributes #1 = { nounwind "cj_fast_call" }

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
