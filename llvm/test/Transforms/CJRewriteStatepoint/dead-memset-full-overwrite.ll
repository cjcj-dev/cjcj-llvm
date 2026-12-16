; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -passes='cj-rewrite-statepoint<O2>,verify,verify<safepoint-ir>' -S < %s | FileCheck %s
; RUN: opt -passes='cj-rewrite-statepoint<O0>,verify,verify<safepoint-ir>' -S < %s | FileCheck %s --check-prefix=O0
;
; CJRewriteStatepoint inserts a zero initializer for a stack struct that is
; reachable through a phi/select, so that a safepoint cannot make the GC scan
; uninitialized reference slots.  eliminateDeadMemset drops that initializer
; again once every reference slot it initializes has been overwritten by a
; write that provably runs before the struct can be observed.
;
; A write only discharges the slots it actually covers: a store to the non-GC
; header (the TypeInfo pointer at offset 0 in Cangjie IR) or a write to a single
; reference slot leaves the other slots uninitialized, so the initializer has to
; stay.  Likewise nothing between the initializer and the overwrite may be able
; to observe the slots: a safepoint would scan them, and a transfer may read the
; very object it writes.
;
; %rec is a typical Cangjie aggregate: a TypeInfo header at offset 0 followed by
; two reference fields at offsets 8 and 16, so an initializer covers 24 bytes.

target triple = "x86_64-unknown-linux-gnu"

%rec = type { i64, ptr addrspace(1), ptr addrspace(1) }

; A safepoint before the alloca forces the pass to insert its own initializer.
declare void @entry_safepoint()
declare void @sink(ptr addrspace(1))
declare void @llvm.memset.p0.i64(ptr writeonly, i8, i64, i1 immarg)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)
declare void @llvm.memmove.p0.p0.i64(ptr, ptr, i64, i1 immarg)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture)
declare void @observe_holder(ptr)

; Only the header is written, so both reference slots still need the
; initializer.

; CHECK-LABEL: define void @keep_header_only
; CHECK:         [[OBJ:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ]], i8 0, i64 24, i1 false)
; CHECK-NEXT:    store i64 0, ptr [[OBJ]], align 8
; CHECK:         @llvm.cj.gc.statepoint{{.*}}@sink{{.*}}"struct-live"(ptr [[OBJ]])

define void @keep_header_only(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  store i64 0, ptr %obj, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; Both reference slots are written after the initializer.

; CHECK-LABEL: define void @drop_all_slots
; CHECK:         [[OBJ2:%.*]] = alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         [[FLD0:%.*]] = getelementptr inbounds %rec, ptr [[OBJ2]], i64 0, i32 1
; CHECK-NEXT:    store ptr addrspace(1) null, ptr [[FLD0]], align 8
; CHECK-NEXT:    [[FLD1:%.*]] = getelementptr inbounds %rec, ptr [[OBJ2]], i64 0, i32 2
; CHECK-NEXT:    store ptr addrspace(1) null, ptr [[FLD1]], align 8
; O0-LABEL: define void @drop_all_slots
; O0:       %obj = alloca %rec
; O0-NEXT:  call void @llvm.memset.p0.i64(ptr align 8 %obj, i8 0, i64 24, i1 false)

define void @drop_all_slots(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store ptr addrspace(1) null, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %fld1, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; Analyze each lifetime's initializer. Only the first region overwrites both
; slots before the object can be scanned.

; CHECK-LABEL: define void @drop_lifetime_initializer
; CHECK:         call void @llvm.lifetime.start.p0(i64 24, ptr %obj)
; CHECK-NOT:     call void @llvm.memset
; CHECK:         store ptr addrspace(1) null
; CHECK:         store ptr addrspace(1) null
; CHECK:         call void @llvm.lifetime.end.p0(i64 24, ptr %obj)
; CHECK-NEXT:    call void @llvm.lifetime.start.p0(i64 24, ptr %obj)
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 %obj, i8 0, i64 24, i1 false)
; CHECK:         @llvm.cj.gc.statepoint{{.*}}@sink{{.*}}"struct-live"(ptr %obj)

define void @drop_lifetime_initializer(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  call void @llvm.lifetime.start.p0(i64 24, ptr %obj)
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store ptr addrspace(1) null, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %fld1, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  call void @llvm.lifetime.end.p0(i64 24, ptr %obj)
  call void @llvm.lifetime.start.p0(i64 24, ptr %obj)
  %next = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %next)
  ret void
}

; A holder can keep the stack object live across a safepoint. Its pointee
; initializer is preserved even if there are writes covering both slots.
; CHECK-LABEL: define void @keep_stack_pointee_initializer
; CHECK:         %obj = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 %obj, i8 0, i64 24, i1 false)
; CHECK:         @llvm.cj.gc.statepoint{{.*}}@observe_holder{{.*}}"struct-live"(ptr %holder, ptr %obj)
define void @keep_stack_pointee_initializer() gc "cangjie" {
entry:
  call void @entry_safepoint()
  %holder = alloca { ptr addrspace(1) }, align 8
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store ptr addrspace(1) null, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %fld1, align 8
  %addr = addrspacecast ptr %obj to ptr addrspace(1)
  store ptr addrspace(1) %addr, ptr %holder, align 8
  call void @observe_holder(ptr %holder)
  ret void
}

; A zero fill written by the program itself covers the whole object, so it
; initializes both slots and the inserted initializer is redundant.

; CHECK-LABEL: define void @drop_by_zero_fill
; CHECK-NOT:     call void @llvm.memset.p0.i64(ptr align 8
; CHECK:         call void @llvm.memset.p0.i64(ptr %obj, i8 0, i64 24, i1 false)

define void @drop_by_zero_fill(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  call void @llvm.memset.p0.i64(ptr %obj, i8 0, i64 24, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; Integer zero stores are equivalent to null references for initialization.

; CHECK-LABEL: define void @drop_by_zero_stores
; CHECK:         alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         store i64 0
; CHECK-NEXT:    getelementptr inbounds %rec
; CHECK-NEXT:    store i64 0

define void @drop_by_zero_stores(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store i64 0, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store i64 0, ptr %fld1, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; One zero fill can cover multiple consecutive reference slots.

; CHECK-LABEL: define void @drop_by_wide_zero_fill
; CHECK-NOT:     call void @llvm.memset.p0.i64(ptr align 8 {{.*}}, i8 0, i64 24
; CHECK:         call void @llvm.memset.p0.i64(ptr %payload, i8 0, i64 16, i1 false)

define void @drop_by_wide_zero_fill(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %payload = getelementptr inbounds i8, ptr %obj, i64 8
  call void @llvm.memset.p0.i64(ptr %payload, i8 0, i64 16, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; A write that starts before a slot but ends inside it is not full coverage.

; CHECK-LABEL: define void @keep_straddling_zero_store
; CHECK:         alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 {{.*}}, i8 0, i64 24, i1 false)

define void @keep_straddling_zero_store(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %offset = getelementptr inbounds i8, ptr %obj, i64 4
  store i64 0, ptr %offset, align 4
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; A narrow write does not cover a complete pointer slot.

; CHECK-LABEL: define void @keep_narrow_zero_store
; CHECK:         alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 {{.*}}, i8 0, i64 24, i1 false)

define void @keep_narrow_zero_store(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store i32 0, ptr %fld0, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; Only one of the two reference slots is written, so the initializer is still
; required for the other one.

; CHECK-LABEL: define void @keep_partial_slots
; CHECK:         [[OBJ3:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ3]], i8 0, i64 24, i1 false)
; CHECK:         [[FLD2:%.*]] = getelementptr inbounds %rec, ptr [[OBJ3]], i64 0, i32 1
; CHECK-NEXT:    store ptr addrspace(1) null, ptr [[FLD2]], align 8

define void @keep_partial_slots(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store ptr addrspace(1) null, ptr %fld0, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; A safepoint between the initializer and the writes makes the slots live before
; they are written, so the initializer cannot be removed.

; CHECK-LABEL: define void @keep_safepoint_between
; CHECK:         [[OBJ4:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ4]], i8 0, i64 24, i1 false)
; CHECK:         @llvm.cj.gc.statepoint{{.*}}@sink{{.*}}"struct-live"(ptr [[OBJ4]])
; CHECK:         store ptr addrspace(1) null

define void @keep_safepoint_between(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store ptr addrspace(1) null, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %fld1, align 8
  %after = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %after)
  ret void
}

; The transfer copies the object onto itself, so its source is the uninitialized
; slot.  It cannot stand in for the initializer.

; CHECK-LABEL: define void @keep_self_transfer
; CHECK:         [[OBJ5:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ5]], i8 0, i64 24, i1 false)

define void @keep_self_transfer(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %obj, ptr %obj, i64 24, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; The writes are in another block, so they are not known to run before the
; initializer can be observed and the initializer is kept.

; CHECK-LABEL: define void @keep_redef_in_other_block
; CHECK:         [[OBJ6:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ6]], i8 0, i64 24, i1 false)

define void @keep_redef_in_other_block(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  br label %bb0

bb0:
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store ptr addrspace(1) null, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %fld1, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; A copy of the whole object from a pointer argument initializes every reference
; slot at once; this is the shape the frontend emits when an aggregate argument
; is passed by value, so the inserted initializer is redundant.

; CHECK-LABEL: define void @drop_by_argument_copy
; CHECK-NOT:     call void @llvm.memset
; CHECK:         call void @llvm.memcpy.p0.p0.i64

define void @drop_by_argument_copy(ptr %src, i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %obj, ptr %src, i64 24, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; The source is chosen by a select, so it may be the object itself and the copy
; may forward the uninitialized slots.

; CHECK-LABEL: define void @keep_select_copy
; CHECK:         [[OBJ7:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ7]], i8 0, i64 24, i1 false)

define void @keep_select_copy(ptr %src, i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %sel = select i1 true, ptr %src, ptr %obj
  call void @llvm.memcpy.p0.p0.i64(ptr %obj, ptr %sel, i64 24, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; The copy stops before the last reference slot.  That slot is stored separately,
; so accepting the partial copy would let every slot look initialized; rejecting
; it is therefore the only reason the initializer stays.

; CHECK-LABEL: define void @keep_partial_copy
; CHECK:         [[OBJ8:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ8]], i8 0, i64 24, i1 false)

define void @keep_partial_copy(ptr %src, i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %obj, ptr %src, i64 16, i1 false)
  %last = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %last, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; A volatile copy is an observable access, so it cannot stand in for the
; initializer.

; CHECK-LABEL: define void @keep_volatile_copy
; CHECK:         [[OBJ9:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ9]], i8 0, i64 24, i1 false)

define void @keep_volatile_copy(ptr %src, i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %obj, ptr %src, i64 24, i1 true)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; A source computed by a GEP can point into any object, so it is not accepted
; either.

; CHECK-LABEL: define void @keep_gep_copy
; CHECK:         [[OBJ10:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ10]], i8 0, i64 24, i1 false)

define void @keep_gep_copy(ptr %src, i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %srcgep = getelementptr inbounds i8, ptr %src, i64 8
  call void @llvm.memcpy.p0.p0.i64(ptr %obj, ptr %srcgep, i64 24, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; Only an ordinary memcpy is accepted.  A full-object memmove from the same
; argument must not discharge the slots.

; CHECK-LABEL: define void @keep_memmove_copy
; CHECK:         [[OBJ11:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ11]], i8 0, i64 24, i1 false)

define void @keep_memmove_copy(ptr %src, i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  call void @llvm.memmove.p0.p0.i64(ptr %obj, ptr %src, i64 24, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}

; The destination must be the start of the object.  Use a two-element alloca so
; the offset copy remains in bounds while its length equals the element size.

; CHECK-LABEL: define void @keep_offset_dest_copy
; CHECK:         [[OBJ12:%.*]] = alloca %rec, i64 2
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ12]], i8 0, i64 24, i1 false)

define void @keep_offset_dest_copy(ptr %src, i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, i64 2, align 8
  %dst = getelementptr inbounds i8, ptr %obj, i64 8
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 24, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink(ptr addrspace(1) %casted)
  ret void
}
