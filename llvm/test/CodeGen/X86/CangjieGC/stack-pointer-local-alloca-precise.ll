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
; 3. Counterexample A (indirect reload): storing OutArgPtr into a local alloca,
;    reloading it indirectly through a non-FI address, and clearing the slot
;    before STATEPOINT still clears Precise (FuncFlags = 1).
; 4. Counterexample B (escaping local alloca holding OutArgPtr): storing
;    OutArgPtr into a local alloca and passing the local alloca address to
;    STATEPOINT clears Precise (FuncFlags = 1).

declare void @consume(i64*)
declare void @consume_ptrptr(i64**)
declare token @llvm.cj.gc.statepoint(...)

; CHECK-LABEL: local_alloca_statepoint_stays_precise:
; CHECK-LABEL: incoming_ancestor_ptr_drops_precise:
; CHECK-LABEL: out_ptr_stored_local_indirect_reload_drops_precise:
; CHECK-LABEL: out_ptr_stored_local_passed_drops_precise:
; CHECK-LABEL: .Lmethod_desc.local_alloca_statepoint_stays_precise:
; CHECK:       .org .Lmethod_desc.local_alloca_statepoint_stays_precise+28, 0
; CHECK-NEXT:  .{{(long|word)}} 3
; CHECK-LABEL: .Lmethod_desc.incoming_ancestor_ptr_drops_precise:
; CHECK:       .org .Lmethod_desc.incoming_ancestor_ptr_drops_precise+28, 0
; CHECK-NEXT:  .{{(long|word)}} 1
; CHECK-LABEL: .Lmethod_desc.out_ptr_stored_local_indirect_reload_drops_precise:
; CHECK:       .org .Lmethod_desc.out_ptr_stored_local_indirect_reload_drops_precise+28, 0
; CHECK-NEXT:  .{{(long|word)}} 1
; CHECK-LABEL: .Lmethod_desc.out_ptr_stored_local_passed_drops_precise:
; CHECK:       .org .Lmethod_desc.out_ptr_stored_local_passed_drops_precise+28, 0
; CHECK-NEXT:  .{{(long|word)}} 1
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

define i64 @out_ptr_stored_local_indirect_reload_drops_precise(i64* %out_ptr, i1 %cond) gc "cangjie" {
entry:
  %local = alloca i64*, align 8
  %other = alloca i64*, align 8
  store i64* %out_ptr, i64** %local, align 8
  store i64* null, i64** %other, align 8
  %ptr = select i1 %cond, i64** %local, i64** %other
  %reloaded = load volatile i64*, i64** %ptr, align 8
  store volatile i64* null, i64** %local, align 8
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 2, i32 0, void (i64*)* @consume, i32 1, i32 0, i64* %reloaded)
  %res = load volatile i64, i64* %reloaded, align 8
  ret i64 %res
}

define i64 @out_ptr_stored_local_passed_drops_precise(i64* %out_ptr) gc "cangjie" {
entry:
  %local = alloca i64*, align 8
  store i64* %out_ptr, i64** %local, align 8
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, void (i64**)* @consume_ptrptr, i32 1, i32 0, i64** %local)
  %p = load volatile i64*, i64** %local, align 8
  %res = load volatile i64, i64* %p, align 8
  ret i64 %res
}
