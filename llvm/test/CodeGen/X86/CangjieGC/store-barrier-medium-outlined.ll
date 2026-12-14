; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=OUTLINED
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -cj-nonloop-barrier-threshold=16 -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=THRESH16
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -cj-outline-store-barrier-medium=false -cj-skip-fast-path-in-minsize=false -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=INLINE
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -print-module-scope -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=HELPER
; RUN: llc --cangjie-pipeline -mtriple=x86_64-pc-windows-gnu -print-module-scope -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=HELPER-DYN
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu < %s | FileCheck %s --check-prefix=ASM-X86
; RUN: llc --cangjie-pipeline -mtriple=x86_64-pc-windows-gnu < %s | FileCheck %s --check-prefix=ASM-WIN64

target triple = "x86_64-unknown-linux-gnu"

declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)

; Regular function: two strong write barriers share one outlined __cj_store_barrier_medium_slow helper.
; OUTLINED-LABEL: define void @hot_stores(
; OUTLINED-NOT: storeMedium:
; OUTLINED-NOT: storeAppend:
; OUTLINED: call void @__cj_store_barrier_medium_slow(i64
; OUTLINED: call void @__cj_store_barrier_medium_slow(i64
; OUTLINED-NOT: call void @CJ_MCC_StoreBarrierOnHeapField(
; INLINE-LABEL: define void @hot_stores(
; INLINE: storeMedium:
; INLINE: storeAppend:
; INLINE: call void @CJ_MCC_StoreBarrierOnHeapField(
define void @hot_stores(i8 addrspace(1)* %base, i8 addrspace(1)* %val) gc "cangjie" {
entry:
  %f0 = getelementptr i8, i8 addrspace(1)* %base, i64 8
  %s0 = bitcast i8 addrspace(1)* %f0 to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  %f1 = getelementptr i8, i8 addrspace(1)* %base, i64 16
  %s1 = bitcast i8 addrspace(1)* %f1 to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s1, i32 1)
  ret void
}

; NoKeepAlive write barrier (strength 2) must stay out of @__cj_store_barrier_medium_slow
; and invoke CJ_MCC_StoreBarrierOnHeapFieldNoKeepAlive directly.
; OUTLINED-LABEL: define void @nokeepalive_store(
; OUTLINED-NOT: call void @__cj_store_barrier_medium_slow
; OUTLINED: call void @CJ_MCC_StoreBarrierOnHeapFieldNoKeepAlive(
define void @nokeepalive_store(i8 addrspace(1)* %base, i8 addrspace(1)* %val) gc "cangjie" {
entry:
  %f0 = getelementptr i8, i8 addrspace(1)* %base, i64 8
  %s0 = bitcast i8 addrspace(1)* %f0 to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 2)
  ret void
}

; Cold/minsize function: uses compact runtime accessors instead of inline barrier fast paths.
; OUTLINED-LABEL: define i8 addrspace(1)* @cold_minsize_barriers(
; OUTLINED-NOT: loadFast:
; OUTLINED-NOT: storeFast:
; OUTLINED: call i8 addrspace(1)* @CJ_MCC_ReadRefField(
; OUTLINED: call void @CJ_MCC_WriteRefField_Strong(
; INLINE-LABEL: define i8 addrspace(1)* @cold_minsize_barriers(
; INLINE: storeFast:
define i8 addrspace(1)* @cold_minsize_barriers(i8 addrspace(1)* %base, i8 addrspace(1)* %val) #0 gc "cangjie" {
entry:
  %f0 = getelementptr i8, i8 addrspace(1)* %base, i64 8
  %s0 = bitcast i8 addrspace(1)* %f0 to i8 addrspace(1)* addrspace(1)*
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  ret i8 addrspace(1)* %r
}

; Cold/minsize loop: must NOT run slot-domain-reuse loop cloning or emit unused
; @__cj_heap_range_scan_slow calls when fast paths are skipped for minsize.
; OUTLINED-LABEL: define void @cold_minsize_loop(
; OUTLINED-NOT: __cj_heap_range_scan_slow
; OUTLINED-NOT: .fallback
; OUTLINED-NOT: loadFast:
; OUTLINED-NOT: storeFast:
; OUTLINED: call i8 addrspace(1)* @CJ_MCC_ReadRefField(
; OUTLINED: call void @CJ_MCC_WriteRefField_Strong(
define void @cold_minsize_loop(i8 addrspace(1)* %base, i8 addrspace(1)* %val, i64 %n) #0 gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %off = shl i64 %i, 3
  %p = getelementptr i8, i8 addrspace(1)* %base, i64 %off
  %s = bitcast i8 addrspace(1)* %p to i8 addrspace(1)* addrspace(1)*
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s, i32 1)
  %next = add nuw i64 %i, 1
  %cmp = icmp slt i64 %next, %n
  br i1 %cmp, label %loop, label %exit

exit:
  ret void
}

; Cold/minsize function with proven-elided barriers: elided accesses stay inline
; (uncoloring load / painted store) without runtime accessor calls.
; OUTLINED-LABEL: define i8 addrspace(1)* @cold_minsize_elided(
; OUTLINED-NOT: CJ_MCC_ReadRefField
; OUTLINED-NOT: CJ_MCC_WriteRefField_Strong
; OUTLINED: lshr i64
; OUTLINED: store atomic i64
define i8 addrspace(1)* @cold_minsize_elided(i8 addrspace(1)* %base, i8 addrspace(1)* %val) #0 gc "cangjie" {
entry:
  %f0 = getelementptr i8, i8 addrspace(1)* %base, i64 8
  %s0 = bitcast i8 addrspace(1)* %f0 to i8 addrspace(1)* addrspace(1)*
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0), !cj.barrier.elided !0
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1), !cj.barrier.elided !0
  ret i8 addrspace(1)* %r
}

; Cold unreachable-terminated exit block inside a hot function uses compact
; runtime accessors while the hot block keeps inline fast paths.
; OUTLINED-LABEL: define void @hot_with_cold_exit(
; OUTLINED: call void @__cj_store_barrier_medium_slow(
; OUTLINED: cold_exit:
; OUTLINED: call void @CJ_MCC_WriteRefField_Strong(
; OUTLINED: unreachable
define void @hot_with_cold_exit(i8 addrspace(1)* %base, i8 addrspace(1)* %val, i1 %fail) gc "cangjie" {
entry:
  %f0 = getelementptr i8, i8 addrspace(1)* %base, i64 8
  %s0 = bitcast i8 addrspace(1)* %f0 to i8 addrspace(1)* addrspace(1)*
  br i1 %fail, label %cold_exit, label %hot

hot:
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  ret void

cold_exit:
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  unreachable
}

; Non-loop barrier burst (>= 16 non-loop barriers) + hot loop:
; Under default threshold=0, non-loop barriers keep inline fast paths so hot
; loop-free callees (e.g. Richards HandlerTask.run) never regress.
; Under opt-in -cj-nonloop-barrier-threshold=16, non-loop barriers use compact
; runtime accessors while loop barriers keep inline fast paths.
; OUTLINED-LABEL: define void @nonloop_burst_with_hot_loop(
; OUTLINED: storeFast:
; OUTLINED: loop:
; THRESH16-LABEL: define void @nonloop_burst_with_hot_loop(
; THRESH16-NOT: storeFast:
; THRESH16: call void @CJ_MCC_WriteRefField_Strong(
; THRESH16: loop:
; THRESH16: storeFast:
; THRESH16: call void @__cj_store_barrier_medium_slow(
define void @nonloop_burst_with_hot_loop(i8 addrspace(1)* %base, i8 addrspace(1)* %val, i64 %n) gc "cangjie" {
entry:
  %f0 = getelementptr i8, i8 addrspace(1)* %base, i64 8
  %s0 = bitcast i8 addrspace(1)* %f0 to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %off = shl i64 %i, 3
  %p = getelementptr i8, i8 addrspace(1)* %base, i64 %off
  %s = bitcast i8 addrspace(1)* %p to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s, i32 1)
  %next = add nuw i64 %i, 1
  %cmp = icmp slt i64 %next, %n
  br i1 %cmp, label %loop, label %exit

exit:
  ret void
}

; Compact non-loop read burst (under opt-in -cj-nonloop-barrier-threshold=16) +
; hot loop: analyzeSlotDomainLeaders must ignore CompactBarriers so it neither
; emits a dead cj.read.size range probe nor records a phantom leader that
; suppresses loop preheader domain hoisting (cj.loop.inheap) for %b0.
; THRESH16-LABEL: define i8 addrspace(1)* @nonloop_read_burst_preserves_loop_hoist(
; THRESH16-NOT: cj.read.size
; THRESH16: call i8 addrspace(1)* @CJ_MCC_ReadRefField(
; THRESH16: cj.loop.inheap
; THRESH16: loop:
; THRESH16: loadFast:
define i8 addrspace(1)* @nonloop_read_burst_preserves_loop_hoist(i8 addrspace(1)* dereferenceable(16) %b0, i8 addrspace(1)* %b1, i8 addrspace(1)* %b2, i64 %n) gc "cangjie" {
entry:
  %s0 = bitcast i8 addrspace(1)* %b0 to i8 addrspace(1)* addrspace(1)*
  %s1 = bitcast i8 addrspace(1)* %b1 to i8 addrspace(1)* addrspace(1)*
  %s2 = bitcast i8 addrspace(1)* %b2 to i8 addrspace(1)* addrspace(1)*
  %r0 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r1 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b1, i8 addrspace(1)* addrspace(1)* %s1)
  %r2 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b2, i8 addrspace(1)* addrspace(1)* %s2)
  %r3 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r4 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r5 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r6 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r7 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r8 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r9 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r10 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r11 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r12 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r13 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r14 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %r15 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %rl = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %b0, i8 addrspace(1)* addrspace(1)* %s0)
  %next = add nuw i64 %i, 1
  %cmp = icmp slt i64 %next, %n
  br i1 %cmp, label %loop, label %exit

exit:
  ret i8 addrspace(1)* %rl
}

; Linux GNU LP64: single shared module-local cold helper uses gc "cangjie"
; (managed frame contract) and fixed ABI offsets (824 / 16 / 8).
; HELPER-LABEL: define internal void @__cj_store_barrier_medium_slow(i64 %place, i8* %gcdata) unnamed_addr #{{[0-9]+}} gc "cangjie"
; HELPER-NOT: g_cjStoreBarrier
; HELPER: getelementptr i8, i8* %cj.store.buffer, i64 824
; HELPER: append:
; HELPER: sub i64 %cj.store.current, 16
; HELPER: getelementptr i8, i8* %cj.store.entry, i64 8
; HELPER: slow:
; HELPER: tail call void @CJ_MCC_StoreBarrierOnHeapField(
; INLINE-NOT: define internal void @__cj_store_barrier_medium_slow

; Non-GNU/Win64 target: helper falls back to dynamic g_cjStoreBarrier* offset globals.
; HELPER-DYN-LABEL: define internal void @__cj_store_barrier_medium_slow(i64 %place, i8* %gcdata) unnamed_addr #{{[0-9]+}} gc "cangjie"
; HELPER-DYN: load i64, i64* @g_cjStoreBarrierBufferCurrentOffset
; HELPER-DYN: append:
; HELPER-DYN: load i64, i64* @g_cjStoreBarrierEntrySize
; HELPER-DYN: load i64, i64* @g_cjStoreBarrierBufferBufferOffset
; HELPER-DYN: load i64, i64* @g_cjStoreBarrierEntryPOffset
; HELPER-DYN: load i64, i64* @g_cjStoreBarrierEntryPrevOffset
; HELPER-DYN: slow:
; HELPER-DYN: tail call void @CJ_MCC_StoreBarrierOnHeapField(

; Managed frame prologue + no return-poll verification on Linux x86_64 and Win64:
; helper saves FP and start_pc at (fa-1), returns without a return-poll safepoint,
; and tail-jumps into CJ_MCC_StoreBarrierOnHeapField.
; ASM-X86-LABEL: __cj_store_barrier_medium_slow:
; ASM-X86: pushq %rbp
; ASM-X86: movq %rsp, %rbp
; ASM-X86: callq
; ASM-X86-NOT: CJ_MCC_HandleSafepoint
; ASM-X86-NOT: CJ_MCC_ReturnPoll
; ASM-X86: popq %rbp
; ASM-X86-NEXT: retq
; ASM-X86: jmp CJ_MCC_StoreBarrierOnHeapField
;
; ASM-WIN64-LABEL: __cj_store_barrier_medium_slow:
; ASM-WIN64: .seh_proc __cj_store_barrier_medium_slow
; ASM-WIN64: pushq %rbp
; ASM-WIN64: movq %rsp, %rbp
; ASM-WIN64-NOT: CJ_MCC_HandleSafepoint
; ASM-WIN64-NOT: CJ_MCC_ReturnPoll
; ASM-WIN64: popq %rbp
; ASM-WIN64-NEXT: retq
; ASM-WIN64: jmp CJ_MCC_StoreBarrierOnHeapField

attributes #0 = { cold minsize noinline optsize }
!0 = !{}
