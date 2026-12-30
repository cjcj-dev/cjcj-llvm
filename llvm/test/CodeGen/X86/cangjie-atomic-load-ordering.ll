; REQUIRES: aarch64-registered-target
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -verify-machineinstrs -filetype=null %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -start-before=cj-barrier-lowering -verify-machineinstrs -filetype=null %s

; Verify that llvm.cj.atomic.load decodes C11 AtomicOrderingCABI values
; (0=relaxed, 1=consume, 2=acquire, 3=release, 4=acq_rel, 5=seq_cst) explicitly:
; - 0 (relaxed) lowers to atomic monotonic (never NotAtomic), including when
;   dominated/elided.
; - 1 (consume) and 2 (acquire) lower to atomic acquire (never invalid enum 3).
; - 5 (seq_cst) lowers to atomic seq_cst.
; - Invalid load orderings (3=release, 4=acq_rel) fall back to the runtime
;   slow-path accessor CJ_MCC_AtomicReadReference instead of emitting illegal
;   LoadInst orderings.
; - Plain llvm.cj.gcread.ref remains a non-atomic load.

declare ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1), ptr addrspace(1), i32)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @use(ptr addrspace(1)) "gc-leaf-function"

; CHECK-LABEL: define ptr addrspace(1) @atomic_load_relaxed(
; CHECK:       load atomic ptr addrspace(1), ptr addrspace(1) %slot monotonic, align 8, !cj.colored.value
; CHECK-NOT:   load ptr addrspace(1), ptr addrspace(1) %slot
define ptr addrspace(1) @atomic_load_relaxed(ptr addrspace(1) %obj, ptr addrspace(1) %slot) gc "cangjie" {
  %v = call ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1) %obj, ptr addrspace(1) %slot, i32 0)
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: define ptr addrspace(1) @atomic_load_relaxed_elided(
; CHECK:       load atomic ptr addrspace(1), ptr addrspace(1) %f monotonic, align 8, !cj.colored.value
; CHECK:       load atomic ptr addrspace(1), ptr addrspace(1) %f monotonic, align 8, !cj.colored.value
; CHECK-NOT:   load ptr addrspace(1), ptr addrspace(1) %f
define ptr addrspace(1) @atomic_load_relaxed_elided(ptr addrspace(1) %obj) gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %obj, i64 8, !cj.heap.slot !0
  %a = call ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 0)
  call void @use(ptr addrspace(1) %a)
  %b = call ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 0)
  ret ptr addrspace(1) %b
}

; CHECK-LABEL: define ptr addrspace(1) @atomic_load_consume(
; CHECK:       load atomic ptr addrspace(1), ptr addrspace(1) %slot acquire, align 8, !cj.colored.value
define ptr addrspace(1) @atomic_load_consume(ptr addrspace(1) %obj, ptr addrspace(1) %slot) gc "cangjie" {
  %v = call ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1) %obj, ptr addrspace(1) %slot, i32 1)
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: define ptr addrspace(1) @atomic_load_acquire(
; CHECK:       load atomic ptr addrspace(1), ptr addrspace(1) %slot acquire, align 8, !cj.colored.value
define ptr addrspace(1) @atomic_load_acquire(ptr addrspace(1) %obj, ptr addrspace(1) %slot) gc "cangjie" {
  %v = call ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1) %obj, ptr addrspace(1) %slot, i32 2)
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: define ptr addrspace(1) @atomic_load_seq_cst(
; CHECK:       load atomic ptr addrspace(1), ptr addrspace(1) %slot seq_cst, align 8, !cj.colored.value
define ptr addrspace(1) @atomic_load_seq_cst(ptr addrspace(1) %obj, ptr addrspace(1) %slot) gc "cangjie" {
  %v = call ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1) %obj, ptr addrspace(1) %slot, i32 5)
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: define ptr addrspace(1) @atomic_load_release_fallback(
; CHECK-NOT:   load atomic
; CHECK:       call ptr addrspace(1) @CJ_MCC_AtomicReadReference(ptr addrspace(1) %obj, ptr addrspace(1) %slot, i32 3)
define ptr addrspace(1) @atomic_load_release_fallback(ptr addrspace(1) %obj, ptr addrspace(1) %slot) gc "cangjie" {
  %v = call ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1) %obj, ptr addrspace(1) %slot, i32 3)
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: define ptr addrspace(1) @atomic_load_acq_rel_fallback(
; CHECK-NOT:   load atomic
; CHECK:       call ptr addrspace(1) @CJ_MCC_AtomicReadReference(ptr addrspace(1) %obj, ptr addrspace(1) %slot, i32 4)
define ptr addrspace(1) @atomic_load_acq_rel_fallback(ptr addrspace(1) %obj, ptr addrspace(1) %slot) gc "cangjie" {
  %v = call ptr addrspace(1) @llvm.cj.atomic.load(ptr addrspace(1) %obj, ptr addrspace(1) %slot, i32 4)
  ret ptr addrspace(1) %v
}

; Control arm: plain gcread.ref stays non-atomic.
; CHECK-LABEL: define ptr addrspace(1) @plain_gcread_ref(
; CHECK:       load ptr addrspace(1), ptr addrspace(1) %f, align 8, !cj.colored.value
; CHECK-NOT:   load atomic
define ptr addrspace(1) @plain_gcread_ref(ptr addrspace(1) %obj) gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %obj, i64 8, !cj.heap.slot !0
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  ret ptr addrspace(1) %v
}

!0 = !{}
