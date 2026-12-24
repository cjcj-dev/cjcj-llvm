; REQUIRES: aarch64, x86
; RUN: rm -rf %t && split-file %s %t

; --- x86_64 ---
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -relocation-model=pic -function-sections -filetype=obj %t/main.ll -o %t/main.x86_64.o
; Verify assembly output with SHF_LINK_ORDER round-trips through llvm-mc.
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -relocation-model=pic -function-sections %t/main.ll -o %t/main.x86_64.s
; RUN: llvm-mc -triple=x86_64-unknown-linux-gnu -filetype=obj %t/main.x86_64.s -o %t/main.x86_64.mc.o
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -relocation-model=pic -function-sections -filetype=obj %t/only_dead.ll -o %t/only_dead.x86_64.o
; RUN: llvm-mc -triple=x86_64-unknown-linux-gnu -filetype=obj %t/cjstart.s -o %t/cjstart.x86_64.o

; GC drops unreferenced internal and COMDAT managed functions together with their
; cjmeta_funcmap3 and cjmeta_methodinfo entries, while retaining live functions
; and keeping __start_cjmeta_funcmap3/__stop_cjmeta_funcmap3 valid.
; RUN: ld.lld -shared --gc-sections -z start-stop-gc %t/main.x86_64.o %t/cjstart.x86_64.o -o %t/gc.x86_64.so
; RUN: llvm-readelf -S %t/gc.x86_64.so | FileCheck %s --check-prefixes=GC,X86-GC
; RUN: llvm-nm %t/gc.x86_64.so | FileCheck %s --check-prefix=NM-GC

; Control arm: --no-gc-sections keeps all four managed functions (32 B funcmap3, 128 B methodinfo).
; RUN: ld.lld -shared --no-gc-sections %t/main.x86_64.o %t/cjstart.x86_64.o -o %t/nogc.x86_64.so
; RUN: llvm-readelf -S %t/nogc.x86_64.so | FileCheck %s --check-prefix=NOGC

; Zero-live-managed-function arm: cjmeta_funcmap3 shrinks to 0 bytes cleanly.
; RUN: ld.lld -shared --gc-sections -z start-stop-gc %t/only_dead.x86_64.o %t/cjstart.x86_64.o -o %t/zero.x86_64.so
; RUN: llvm-readelf -S %t/zero.x86_64.so | FileCheck %s --check-prefix=ZERO
; RUN: llvm-nm %t/zero.x86_64.so | FileCheck %s --check-prefix=NM-ZERO

; Relocatable link preserves per-function SHF_LINK_ORDER links.
; RUN: ld.lld -r %t/main.x86_64.o -o %t/rel.x86_64.o
; RUN: llvm-readelf -S %t/rel.x86_64.o | FileCheck %s --check-prefix=REL
; RUN: ld.lld -shared --gc-sections -z start-stop-gc %t/rel.x86_64.o %t/cjstart.x86_64.o -o %t/rel.x86_64.so
; RUN: llvm-readelf -S %t/rel.x86_64.so | FileCheck %s --check-prefixes=REL-GC,X86-REL-GC
; RUN: llvm-nm %t/rel.x86_64.so | FileCheck %s --check-prefix=NM-GC

; The empty retained range marker must stay separate in either input order.
; RUN: ld.lld -r %t/cjstart.x86_64.o %t/only_dead.x86_64.o -o %t/zero0.x86_64.o
; RUN: llvm-readelf -S %t/zero0.x86_64.o | FileCheck %s --check-prefix=REL-ZERO
; RUN: ld.lld -shared --gc-sections -z start-stop-gc %t/zero0.x86_64.o -o %t/zero0.x86_64.so
; RUN: llvm-readelf -S %t/zero0.x86_64.so | FileCheck %s --check-prefix=ZERO
; RUN: llvm-nm %t/zero0.x86_64.so | FileCheck %s --check-prefix=NM-ZERO
; RUN: ld.lld -r %t/only_dead.x86_64.o %t/cjstart.x86_64.o -o %t/zero1.x86_64.o
; RUN: llvm-readelf -S %t/zero1.x86_64.o | FileCheck %s --check-prefix=REL-ZERO
; RUN: ld.lld -shared --gc-sections -z start-stop-gc %t/zero1.x86_64.o -o %t/zero1.x86_64.so
; RUN: llvm-readelf -S %t/zero1.x86_64.so | FileCheck %s --check-prefix=ZERO
; RUN: llvm-nm %t/zero1.x86_64.so | FileCheck %s --check-prefix=NM-ZERO

; --- aarch64 ---
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -relocation-model=pic -function-sections -filetype=obj %t/main.ll -o %t/main.aarch64.o
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -relocation-model=pic -function-sections %t/main.ll -o %t/main.aarch64.s
; RUN: llvm-mc -triple=aarch64-unknown-linux-gnu -filetype=obj %t/main.aarch64.s -o %t/main.aarch64.mc.o
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -relocation-model=pic -function-sections -filetype=obj %t/only_dead.ll -o %t/only_dead.aarch64.o
; RUN: llvm-mc -triple=aarch64-unknown-linux-gnu -filetype=obj %t/cjstart.s -o %t/cjstart.aarch64.o

; RUN: ld.lld -shared --gc-sections -z start-stop-gc %t/main.aarch64.o %t/cjstart.aarch64.o -o %t/gc.aarch64.so
; RUN: llvm-readelf -S %t/gc.aarch64.so | FileCheck %s --check-prefixes=GC,A64-GC
; RUN: llvm-nm %t/gc.aarch64.so | FileCheck %s --check-prefix=NM-GC

; RUN: ld.lld -shared --no-gc-sections %t/main.aarch64.o %t/cjstart.aarch64.o -o %t/nogc.aarch64.so
; RUN: llvm-readelf -S %t/nogc.aarch64.so | FileCheck %s --check-prefix=NOGC

; RUN: ld.lld -shared --gc-sections -z start-stop-gc %t/only_dead.aarch64.o %t/cjstart.aarch64.o -o %t/zero.aarch64.so
; RUN: llvm-readelf -S %t/zero.aarch64.so | FileCheck %s --check-prefix=ZERO
; RUN: llvm-nm %t/zero.aarch64.so | FileCheck %s --check-prefix=NM-ZERO

; RUN: ld.lld -r %t/main.aarch64.o -o %t/rel.aarch64.o
; RUN: llvm-readelf -S %t/rel.aarch64.o | FileCheck %s --check-prefix=REL
; RUN: ld.lld -shared --gc-sections -z start-stop-gc %t/rel.aarch64.o %t/cjstart.aarch64.o -o %t/rel.aarch64.so
; RUN: llvm-readelf -S %t/rel.aarch64.so | FileCheck %s --check-prefixes=REL-GC,A64-REL-GC
; RUN: llvm-nm %t/rel.aarch64.so | FileCheck %s --check-prefix=NM-GC

; RUN: ld.lld -r %t/cjstart.aarch64.o %t/only_dead.aarch64.o -o %t/zero0.aarch64.o
; RUN: llvm-readelf -S %t/zero0.aarch64.o | FileCheck %s --check-prefix=REL-ZERO
; RUN: ld.lld -shared --gc-sections -z start-stop-gc %t/zero0.aarch64.o -o %t/zero0.aarch64.so
; RUN: llvm-readelf -S %t/zero0.aarch64.so | FileCheck %s --check-prefix=ZERO
; RUN: llvm-nm %t/zero0.aarch64.so | FileCheck %s --check-prefix=NM-ZERO
; RUN: ld.lld -r %t/only_dead.aarch64.o %t/cjstart.aarch64.o -o %t/zero1.aarch64.o
; RUN: llvm-readelf -S %t/zero1.aarch64.o | FileCheck %s --check-prefix=REL-ZERO
; RUN: ld.lld -shared --gc-sections -z start-stop-gc %t/zero1.aarch64.o -o %t/zero1.aarch64.so
; RUN: llvm-readelf -S %t/zero1.aarch64.so | FileCheck %s --check-prefix=ZERO
; RUN: llvm-nm %t/zero1.aarch64.so | FileCheck %s --check-prefix=NM-ZERO

; X86-GC-DAG: cjmeta_stackmap PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000013
; A64-GC-DAG: cjmeta_stackmap PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000019
; GC-DAG: cjmeta_methodinfo PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000040
; GC-DAG: cjmeta_funcmap3   PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000010

; After -r the four link-order entries still follow their individual functions.
; The final GC drops both dead functions and their entries, and the dead COMDAT
; metadata. The ordinary method and stack map sections were merged by name in
; -r, so dead_fn's 32-byte method and 16/19-byte stack map survive with live_fn.
; REL-GC-DAG: cjmeta_funcmap3 PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000010
; REL-GC-DAG: cjmeta_methodinfo PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000060
; X86-REL-GC-DAG: cjmeta_stackmap PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000023
; A64-REL-GC-DAG: cjmeta_stackmap PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 00002c

; NM-GC-NOT: dead_comdat
; NM-GC-NOT: dead_fn
; NM-GC-DAG: {{[TW]}} live_comdat
; NM-GC-DAG: T live_fn

; NOGC-DAG: cjmeta_methodinfo PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000080
; NOGC-DAG: cjmeta_funcmap3   PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000020

; ZERO: cjmeta_funcmap3 PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000000
; NM-ZERO: [[EMPTY:[0-9a-f]+]] r __start_cjmeta_funcmap3
; NM-ZERO: [[EMPTY]] r __stop_cjmeta_funcmap3
; NM-ZERO: T native_entry
; NM-ZERO-NOT: unused_fn

; REL-ZERO-DAG: cjmeta_funcmap3 PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000000 00 AR 0
; REL-ZERO-DAG: cjmeta_funcmap3 PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000008 00 AL {{[1-9][0-9]*}}

; REL: cjmeta_funcmap3 PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000008 00 AL{{G?}} {{[1-9][0-9]*}}
; REL: cjmeta_funcmap3 PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000008 00 AL{{G?}} {{[1-9][0-9]*}}
; REL: cjmeta_funcmap3 PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000008 00 AL{{G?}} {{[1-9][0-9]*}}
; REL: cjmeta_funcmap3 PROGBITS {{[0-9a-f]+}} {{[0-9a-f]+}} 000008 00 AL{{G?}} {{[1-9][0-9]*}}

;--- main.ll
$live_comdat = comdat any
$dead_comdat = comdat any

declare void @callee()
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

define void @live_fn() "cj_fast_call" gc "cangjie" {
  call void @live_comdat()
  ret void
}

define internal void @dead_fn() noinline "cj_fast_call" gc "cangjie" {
  %a = alloca ptr addrspace(1)
  store ptr addrspace(1) null, ptr %a
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 41, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0) ["gc-live" (ptr %a)]
  ret void
}

define linkonce_odr void @live_comdat() noinline "cj_fast_call" comdat gc "cangjie" {
  %a = alloca ptr addrspace(1)
  store ptr addrspace(1) null, ptr %a
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 42, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0) ["gc-live" (ptr %a)]
  ret void
}

define linkonce_odr hidden void @dead_comdat() noinline "cj_fast_call" comdat gc "cangjie" {
  %a = alloca ptr addrspace(1)
  store ptr addrspace(1) null, ptr %a
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 43, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0) ["gc-live" (ptr %a)]
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}

;--- only_dead.ll
define void @native_entry() {
  ret void
}

define internal void @unused_fn() noinline "cj_fast_call" gc "cangjie" {
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}

;--- cjstart.s
.macro CJMETA_RANGE sec, flags
  .pushsection \sec,"\flags",@progbits
  .popsection
  .weak   __start_\sec
  .hidden __start_\sec
  .weak   __stop_\sec
  .hidden __stop_\sec
  .quad   __start_\sec
  .quad   __stop_\sec
.endm

  .section cjmeta_header,"awR",@progbits
  .p2align 3
  CJMETA_RANGE cjmeta_methodinfo, a
  CJMETA_RANGE cjmeta_stackmap, a
  CJMETA_RANGE cjmeta_funcmap3, aR
