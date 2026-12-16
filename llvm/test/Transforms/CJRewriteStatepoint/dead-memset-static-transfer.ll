; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -passes='cj-rewrite-statepoint<O2>,verify,verify<safepoint-ir>' -S < %s | FileCheck %s
;
; A whole-object zero fill inserted for GC safety can be dropped once every GC
; slot it initializes has been written.  Two shapes from the standard library
; need a wider notion of "the instructions in between cannot observe the
; object":
;
;   * a promoted aggregate whose payload is filled by a memcpy out of a static
;     global; the source is a constant, so it cannot be the destination slot, so
;     the transfer only has to be skipped and not counted;
;   * an array-of-struct table (the UTFState table of std.unittest.prop_test)
;     whose payload words are copied out of static globals with memcpy and whose
;     reference slots are then written one by one, with the reference values
;     read from a static global through llvm.cj.gcread.static.ref.
;
; A read rooted outside the object is therefore transparent, and the layout map
; does enumerate the reference slots of an array of structs.  A transfer is not a
; slot initializing write in general - it never discharges a slot by itself, so in
; the table case it is the separate reference stores that make the initializer
; redundant - with one exception: a whole-object copy from a pointer argument of
; the function discharges every slot, because a caller-supplied pointer cannot
; name a fresh local alloca.  A transfer whose source is anything else, or the
; object itself, may read an unwritten slot and keeps the initializer, and so does
; anything that runs the collector. Self copies and whole-object argument copies
; are covered in dead-memset-full-overwrite.ll and are not repeated here.
;
; %rec is a plain aggregate: a TypeInfo header at offset 0 and two reference
; fields, 24 bytes in total.  %table mirrors the UTFState table: %tuple is
; 56 bytes, so the enclosing object is 8 (TypeInfo) + 8 (length) +
; 2 * 56 = 128 bytes, and every element holds two reference slots (at element
; offsets 8 and 32) plus two two-word payloads.

target triple = "x86_64-unknown-linux-gnu"

%rec = type { i64, ptr addrspace(1), ptr addrspace(1) }

%arr = type { ptr addrspace(1), i64, i64 }
%utf = type { %arr, %arr }
%tuple = type { i8, i8, %utf }
%table = type { ptr, { i64, [2 x %tuple] } }
%with_vector = type { ptr addrspace(1), <2 x ptr addrspace(1)> }
%nested_inner = type { i8, ptr addrspace(1) }
%with_nested_array = type { ptr addrspace(1), [2 x [2 x %nested_inner]] }

%TypeInfo = type { i8 }

@"UTFState.ti" = external global %TypeInfo

; The static globals the table is filled from.
@rec_static = internal global %rec zeroinitializer
@utf_static = internal global %utf zeroinitializer
@srcp_static = internal global ptr null
@i64_static = internal global i64 0

; A safepoint before the alloca forces the pass to insert its own initializer.
declare void @entry_safepoint()
declare void @sink_rec(ptr addrspace(1))
declare void @sink_table(ptr addrspace(1))
declare void @sink_vector(ptr addrspace(1))
declare void @sink_nested_array(ptr addrspace(1))
declare void @llvm.memset.p0.i64(ptr writeonly, i8, i64, i1 immarg)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)
declare ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr)

; A memcpy whose source is a static global cannot read the object, so it does
; not block the scan; it is not a slot initializing write either, so the two
; reference slots still have to be written, and they are.  Every GC slot is
; covered, so the initializer is removed.

; CHECK-LABEL: define void @drop_static_memcpy_then_ref_stores
; CHECK:         [[OBJ1:%.*]] = alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         call void @llvm.memcpy.p0.p0.i64(ptr align 8 %{{.*}}, ptr align 8 @rec_static, i64 8, i1 false)
; CHECK:         [[FLD0:%.*]] = getelementptr inbounds %rec, ptr [[OBJ1]], i64 0, i32 1
; CHECK-NEXT:    store ptr addrspace(1) null, ptr [[FLD0]], align 8
; CHECK-NEXT:    [[FLD1:%.*]] = getelementptr inbounds %rec, ptr [[OBJ1]], i64 0, i32 2
; CHECK-NEXT:    store ptr addrspace(1) null, ptr [[FLD1]], align 8

define void @drop_static_memcpy_then_ref_stores(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %obj, ptr align 8 @rec_static, i64 8, i1 false)
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store ptr addrspace(1) null, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %fld1, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_rec(ptr addrspace(1) %casted)
  ret void
}

; The UTFState table: the payload words of both elements are copied out of a
; static global and both reference slots of every element are written
; separately, with the values read from the same static global.  Nothing
; between the initializer and the writes can observe the object, all four
; reference slots are covered, so the initializer is removed.

; CHECK-LABEL: define void @drop_array_static_transfer
; CHECK:         [[OBJ2:%.*]] = alloca %table
; CHECK-NOT:     call void @llvm.memset
; CHECK:         [[LEN:%.*]] = getelementptr inbounds %table, ptr [[OBJ2]], i64 0, i32 1, i32 0
; CHECK-NEXT:    store i64 2, ptr [[LEN]], align 8
; CHECK:         [[LASTG:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 1, i32 0))
; CHECK:         [[LASTR:%.*]] = getelementptr inbounds %tuple, ptr %{{.*}}, i64 0, i32 2, i32 1, i32 0
; CHECK-NEXT:    [[LASTRC:%.*]] = addrspacecast ptr [[LASTR]] to ptr addrspace(1)
; CHECK-NEXT:    store ptr addrspace(1) [[LASTG]], ptr addrspace(1) [[LASTRC]], align 8

define void @drop_array_static_transfer(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %table, align 8
  store ptr @"UTFState.ti", ptr %obj, align 8
  %len = getelementptr inbounds %table, ptr %obj, i64 0, i32 1, i32 0
  store i64 2, ptr %len, align 8
  %e0 = getelementptr inbounds %table, ptr %obj, i64 0, i32 1, i32 1, i64 0
  %s0a = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 0, i32 0))
  %r0a = getelementptr inbounds %tuple, ptr %e0, i64 0, i32 2, i32 0, i32 0
  %r0ac = addrspacecast ptr %r0a to ptr addrspace(1)
  store ptr addrspace(1) %s0a, ptr addrspace(1) %r0ac, align 8
  %d0a = getelementptr inbounds %tuple, ptr %e0, i64 0, i32 2, i32 0, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %d0a, ptr align 8 getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 0, i32 1), i64 16, i1 false)
  %s0b = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 1, i32 0))
  %r0b = getelementptr inbounds %tuple, ptr %e0, i64 0, i32 2, i32 1, i32 0
  %r0bc = addrspacecast ptr %r0b to ptr addrspace(1)
  store ptr addrspace(1) %s0b, ptr addrspace(1) %r0bc, align 8
  %d0b = getelementptr inbounds %tuple, ptr %e0, i64 0, i32 2, i32 1, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %d0b, ptr align 8 getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 1, i32 1), i64 16, i1 false)
  %e1 = getelementptr inbounds %table, ptr %obj, i64 0, i32 1, i32 1, i64 1
  %s1a = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 0, i32 0))
  %r1a = getelementptr inbounds %tuple, ptr %e1, i64 0, i32 2, i32 0, i32 0
  %r1ac = addrspacecast ptr %r1a to ptr addrspace(1)
  store ptr addrspace(1) %s1a, ptr addrspace(1) %r1ac, align 8
  %d1a = getelementptr inbounds %tuple, ptr %e1, i64 0, i32 2, i32 0, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %d1a, ptr align 8 getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 0, i32 1), i64 16, i1 false)
  %s1b = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 1, i32 0))
  %r1b = getelementptr inbounds %tuple, ptr %e1, i64 0, i32 2, i32 1, i32 0
  %r1bc = addrspacecast ptr %r1b to ptr addrspace(1)
  store ptr addrspace(1) %s1b, ptr addrspace(1) %r1bc, align 8
  %d1b = getelementptr inbounds %tuple, ptr %e1, i64 0, i32 2, i32 1, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %d1b, ptr align 8 getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 1, i32 1), i64 16, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_table(ptr addrspace(1) %casted)
  ret void
}

; The last reference slot of the last element is never written (its payload is
; still copied), so the initializer still holds the only value the GC may see
; there and has to stay.

; CHECK-LABEL: define void @keep_array_missing_slot
; CHECK:         [[OBJ3:%.*]] = alloca %table
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ3]], i8 0, i64 128, i1 false)
; CHECK:         call void @llvm.memcpy.p0.p0.i64(ptr align 8 %{{.*}}, ptr align 8 getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 1, i32 1), i64 16, i1 false)

define void @keep_array_missing_slot(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %table, align 8
  store ptr @"UTFState.ti", ptr %obj, align 8
  %len = getelementptr inbounds %table, ptr %obj, i64 0, i32 1, i32 0
  store i64 2, ptr %len, align 8
  %e0 = getelementptr inbounds %table, ptr %obj, i64 0, i32 1, i32 1, i64 0
  %s0a = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 0, i32 0))
  %r0a = getelementptr inbounds %tuple, ptr %e0, i64 0, i32 2, i32 0, i32 0
  %r0ac = addrspacecast ptr %r0a to ptr addrspace(1)
  store ptr addrspace(1) %s0a, ptr addrspace(1) %r0ac, align 8
  %d0a = getelementptr inbounds %tuple, ptr %e0, i64 0, i32 2, i32 0, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %d0a, ptr align 8 getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 0, i32 1), i64 16, i1 false)
  %s0b = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 1, i32 0))
  %r0b = getelementptr inbounds %tuple, ptr %e0, i64 0, i32 2, i32 1, i32 0
  %r0bc = addrspacecast ptr %r0b to ptr addrspace(1)
  store ptr addrspace(1) %s0b, ptr addrspace(1) %r0bc, align 8
  %d0b = getelementptr inbounds %tuple, ptr %e0, i64 0, i32 2, i32 1, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %d0b, ptr align 8 getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 1, i32 1), i64 16, i1 false)
  %e1 = getelementptr inbounds %table, ptr %obj, i64 0, i32 1, i32 1, i64 1
  %s1a = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 0, i32 0))
  %r1a = getelementptr inbounds %tuple, ptr %e1, i64 0, i32 2, i32 0, i32 0
  %r1ac = addrspacecast ptr %r1a to ptr addrspace(1)
  store ptr addrspace(1) %s1a, ptr addrspace(1) %r1ac, align 8
  %d1a = getelementptr inbounds %tuple, ptr %e1, i64 0, i32 2, i32 0, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %d1a, ptr align 8 getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 0, i32 1), i64 16, i1 false)
  %d1b = getelementptr inbounds %tuple, ptr %e1, i64 0, i32 2, i32 1, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %d1b, ptr align 8 getelementptr inbounds (%utf, ptr @utf_static, i64 0, i32 1, i32 1), i64 16, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_table(ptr addrspace(1) %casted)
  ret void
}

; A source the analysis cannot resolve to an argument of this function may name
; the object itself, so the copy cannot be assumed to initialize the reference
; slots.  The load from a static global is transparent, ensuring that only the
; memcpy source check keeps the initializer.

; CHECK-LABEL: define void @keep_unknown_source
; CHECK:         [[OBJ5b:%.*]] = alloca %table
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ5b]], i8 0, i64 128, i1 false)

define void @keep_unknown_source(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %table, align 8
  %src = load ptr, ptr @srcp_static, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %obj, ptr align 8 %src, i64 128, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_table(ptr addrspace(1) %casted)
  ret void
}

; A transfer is not a write of a slot: the analysis only counts stores and zero
; fills as initialization, because it does not model the transferred values.
; Here the whole object is copied out of a static global and nothing else writes
; the reference slots, so the initializer stays.  (%drop_static_memcpy_then_ref_stores
; is the same function plus the two reference stores, and does drop it.)

; CHECK-LABEL: define void @keep_static_transfer_only
; CHECK:         [[OBJ7:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ7]], i8 0, i64 24, i1 false)

define void @keep_static_transfer_only(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %obj, ptr align 8 @rec_static, i64 24, i1 false)
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_rec(ptr addrspace(1) %casted)
  ret void
}

; An ordinary load from a global cannot read the target and does not run the
; collector, so the following reference stores can discharge every slot.

; CHECK-LABEL: define void @drop_global_load_then_ref_stores
; CHECK:         [[OBJ8:%.*]] = alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         load i64, ptr @i64_static
; CHECK-NOT:     call void @llvm.memset
; CHECK:         ret void

define void @drop_global_load_then_ref_stores(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %v = load i64, ptr @i64_static, align 8
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store ptr addrspace(1) null, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %fld1, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_rec(ptr addrspace(1) %casted)
  ret void
}

; A load from the target exposes bytes that the initializer still owns, so the
; initializer must stay even though both reference slots are written later.

; CHECK-LABEL: define void @keep_target_load_then_ref_stores
; CHECK:         [[OBJ9:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ9]], i8 0, i64 24, i1 false)

define void @keep_target_load_then_ref_stores(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %v = load i64, ptr %obj, align 8
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store ptr addrspace(1) null, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %fld1, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_rec(ptr addrspace(1) %casted)
  ret void
}

; The static-root read is transparent only when its argument is outside the
; target.  Reading a reference slot in the target keeps the initializer.

; CHECK-LABEL: define void @keep_target_static_read
; CHECK:         [[OBJ10:%.*]] = alloca %rec
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ10]], i8 0, i64 24, i1 false)

define void @keep_target_static_read(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr %fld0)
  store ptr addrspace(1) %v, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %fld1, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_rec(ptr addrspace(1) %casted)
  ret void
}

; Another alloca is disjoint from the target, so a transfer from it is as
; transparent as a transfer from a global.  The separate stores cover the slots.

; CHECK-LABEL: define void @drop_other_alloca_memcpy_then_ref_stores
; CHECK:         [[OBJ11:%.*]] = alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         call void @llvm.memcpy
; CHECK-NOT:     call void @llvm.memset
; CHECK:         ret void

define void @drop_other_alloca_memcpy_then_ref_stores(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %src = alloca [24 x i8], align 8
  %obj = alloca %rec, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %obj, ptr %src, i64 24, i1 false)
  %fld0 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 1
  store ptr addrspace(1) null, ptr %fld0, align 8
  %fld1 = getelementptr inbounds %rec, ptr %obj, i64 0, i32 2
  store ptr addrspace(1) null, ptr %fld1, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_rec(ptr addrspace(1) %casted)
  ret void
}

; The layout map records the scalar reference but not the vector lanes.  Even
; though the scalar store discharges every mapped slot, the initializer must
; stay to protect the unenumerated vector slots.

; CHECK-LABEL: define void @keep_vector_layout
; CHECK:         [[OBJ12:%.*]] = alloca %with_vector
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ12]], i8 0, i64 32, i1 false)

define void @keep_vector_layout(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %with_vector, align 8
  %fld = getelementptr inbounds %with_vector, ptr %obj, i64 0, i32 0
  store ptr addrspace(1) null, ptr %fld, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_vector(ptr addrspace(1) %casted)
  ret void
}

; Nested arrays are mapped recursively. Covering the scalar reference leaves
; the references in the nested elements uninitialized.

; CHECK-LABEL: define void @keep_nested_array_missing_slots
; CHECK:         [[OBJ13:%.*]] = alloca %with_nested_array
; CHECK-NEXT:    call void @llvm.memset.p0.i64(ptr align 8 [[OBJ13]], i8 0, i64 72, i1 false)

define void @keep_nested_array_missing_slots(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %with_nested_array, align 8
  %fld = getelementptr inbounds %with_nested_array, ptr %obj, i64 0, i32 0
  store ptr addrspace(1) null, ptr %fld, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_nested_array(ptr addrspace(1) %casted)
  ret void
}

; CHECK-LABEL: define void @drop_nested_array_full_coverage
; CHECK:         %obj = alloca %with_nested_array
; CHECK-NOT:     call void @llvm.memset
; CHECK:         store ptr addrspace(1) null, ptr %last
define void @drop_nested_array_full_coverage(i1 %cond) gc "cangjie" {
entry:
  call void @entry_safepoint()
  %obj = alloca %with_nested_array, align 8
  store ptr addrspace(1) null, ptr %obj, align 8
  %first = getelementptr inbounds %with_nested_array, ptr %obj, i64 0, i32 1, i64 0, i64 0, i32 1
  store ptr addrspace(1) null, ptr %first, align 8
  %second = getelementptr inbounds %with_nested_array, ptr %obj, i64 0, i32 1, i64 0, i64 1, i32 1
  store ptr addrspace(1) null, ptr %second, align 8
  %third = getelementptr inbounds %with_nested_array, ptr %obj, i64 0, i32 1, i64 1, i64 0, i32 1
  store ptr addrspace(1) null, ptr %third, align 8
  %last = getelementptr inbounds %with_nested_array, ptr %obj, i64 0, i32 1, i64 1, i64 1, i32 1
  store ptr addrspace(1) null, ptr %last, align 8
  %sink = select i1 %cond, ptr %obj, ptr %obj
  %casted = addrspacecast ptr %sink to ptr addrspace(1)
  call void @sink_nested_array(ptr addrspace(1) %casted)
  ret void
}
