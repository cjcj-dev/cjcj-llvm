; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -cangjie-pipeline -O2 %s -o - | FileCheck %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -cangjie-pipeline -O2 %s -o - | FileCheck %s
;
; Verify W25 hardening in CJStackPointerInserter:
; 1. Passing a local-frame alloca address to a STATEPOINT callee preserves
;    CJFuncFlagPreciseStackPtrMap (FuncFlags bit 1 set: 3 = ReturnPoll | Precise)
;    because a local alloca points into the current frame, never an ancestor.
; 2. Passing an incoming potential-ancestor OutArgPtr to a STATEPOINT callee
;    still clears Precise (FuncFlags = 1 = ReturnPoll only).

declare void @consume(i64*)
declare token @llvm.cj.gc.statepoint(...)

; CHECK-LABEL: local_alloca_statepoint_stays_precise:
; CHECK-LABEL: incoming_ancestor_ptr_drops_precise:
; CHECK-LABEL: .Lmethod_desc.local_alloca_statepoint_stays_precise:
; CHECK:       .{{(long|word)}} 3
; CHECK-LABEL: .Lmethod_desc.incoming_ancestor_ptr_drops_precise:
; CHECK:       .{{(long|word)}} 1
define i64 @local_alloca_statepoint_stays_precise(i64 %x) gc "cangjie" {
entry:
  %local = alloca i64, align 8
  store volatile i64 %x, i64* %local, align 8
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void (i64*)* @consume, i32 1, i32 0, i64* %local)
  %res = load volatile i64, i64* %local, align 8
  ret i64 %res
}

define i64 @incoming_ancestor_ptr_drops_precise(i64* %out_ptr) gc "cangjie" {
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, void (i64*)* @consume, i32 1, i32 0, i64* %out_ptr)
  %res = load volatile i64, i64* %out_ptr, align 8
  ret i64 %res
}
