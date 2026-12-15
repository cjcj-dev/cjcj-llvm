; REQUIRES: x86-registered-target
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -mattr=+avx2 -cangjie-pipeline -O2 %s -o - | FileCheck %s

; AVX2 256-bit vector stack spills/reloads (VMOVDQUYmr / VMOVDQUYrm / VMOVUPSY*)
; across a statepoint must preserve CJFuncFlagPreciseStackPtrMap when they do
; not overlap any tracked stack-pointer slot. A 256-bit vector load that DOES
; overlap a tracked stack pointer must still conservatively clear Precise.

@vec_src = external global <4 x i64>, align 32

declare void @callee()
declare token @llvm.cj.gc.statepoint(...)

; Positive: %out is a live stack pointer argument; a 256-bit AVX2 vector loaded
; from @vec_src is spilled and reloaded via 256-bit VMOV* across @callee().
; Precise flag must remain set (FuncFlags = 7 = CJFuncFlagPreciseStackPtrMap |
; CJFuncFlagMayHoldStackOutPtr | 1).
; CHECK-LABEL: avx2_spill_preserves_precise:
; CHECK:       vmov{{(dqu|ups|aps|dqa)}} %ymm
; CHECK:       callq callee
; CHECK:       vmov{{(dqu|ups|aps|dqa)}} {{.*}}%ymm
define <4 x i64> @avx2_spill_preserves_precise(i64* %out) gc "cangjie" {
entry:
  %v = load volatile <4 x i64>, <4 x i64>* @vec_src, align 32
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  store i64 42, i64* %out, align 8
  ret <4 x i64> %v
}

; Negative control: a 256-bit AVX2 load overlapping a tracked stack pointer in
; the same alloca must still drop Precise (FuncFlags = 1).
; CHECK-LABEL: avx2_vector_copy_drops_precise:
define <4 x i64> @avx2_vector_copy_drops_precise(i8* %out) gc "cangjie" {
entry:
  %a = alloca <4 x i64>, align 32
  %p = bitcast <4 x i64>* %a to i8**
  store volatile i8* %out, i8** %p, align 8
  %v = load volatile <4 x i64>, <4 x i64>* %a, align 32
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret <4 x i64> %v
}

; CHECK:      .org .Lmethod_desc.{{.*}}avx2_spill_preserves_precise+28, 0
; CHECK-NEXT: .long 7{{$}}
; CHECK:      .org .Lmethod_desc.{{.*}}avx2_vector_copy_drops_precise+28, 0
; CHECK-NEXT: .long 1{{$}}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"avx2_sp_test"}
