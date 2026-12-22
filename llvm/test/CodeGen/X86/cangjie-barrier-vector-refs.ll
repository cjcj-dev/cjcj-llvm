; REQUIRES: aarch64-registered-target
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -mattr=+avx512f,+avx512vl -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=arm64-apple-darwin -stop-after=cj-barrier-lowering < %s | FileCheck %s

; Barriers are calls. A wide vector must not stay live across them, since its
; spill slot would need stack realignment, which the stackmap rejects.
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -mattr=+avx512f,+avx512vl -verify-machineinstrs -filetype=null %s
; RUN: llc -mtriple=x86_64-apple-darwin -mattr=+avx512f,+avx512vl -verify-machineinstrs -filetype=null %s
; RUN: llc -mtriple=x86_64-w64-mingw32 -mattr=+avx512f,+avx512vl -verify-machineinstrs -filetype=null %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -verify-machineinstrs -filetype=null %s
; RUN: llc -mtriple=arm64-apple-darwin -verify-machineinstrs -filetype=null %s

; Heap reference fields hold encoded words. A vector access to neighbouring
; reference fields (e.g. formed by the SLP vectorizer) must be split so that
; every element goes through the read or write barrier. Stack slots hold plain
; references, so vector accesses to them need no barrier.

@static = global [2 x ptr addrspace(1)] zeroinitializer

; CHECK-LABEL: define void @load_heap(
; CHECK-NOT: load <2 x ptr addrspace(1)>, ptr addrspace(1)
; CHECK: load ptr addrspace(1), ptr addrspace(1) %field, align 8, !cj.colored.value
; CHECK-NOT: insertelement
; CHECK: [[SLOT1:%.*]] = getelementptr i8, ptr addrspace(1) %field, i64 8
; CHECK: load ptr addrspace(1), ptr addrspace(1) [[SLOT1]], align 8, !cj.colored.value
; CHECK: insertelement <2 x ptr addrspace(1)> poison, ptr addrspace(1) %{{.*}}, i64 0
; CHECK: insertelement <2 x ptr addrspace(1)> %{{.*}}, ptr addrspace(1) %{{.*}}, i64 1
; CHECK: store <2 x ptr addrspace(1)> {{.*}}, ptr %dst
define void @load_heap(ptr %dst, ptr addrspace(1) %obj) "frame-pointer"="all" gc "cangjie" {
  %field = getelementptr i8, ptr addrspace(1) %obj, i64 24
  %refs = load <2 x ptr addrspace(1)>, ptr addrspace(1) %field, align 8
  store <2 x ptr addrspace(1)> %refs, ptr %dst, align 8
  ret void
}

; CHECK-LABEL: define void @load_heap_wide(
; CHECK-NOT: load <8 x ptr addrspace(1)>, ptr addrspace(1)
; CHECK-COUNT-8: !cj.colored.value
; CHECK-NOT: !cj.colored.value
; CHECK: ret void
define void @load_heap_wide(ptr %dst, ptr addrspace(1) %obj) "frame-pointer"="all" gc "cangjie" {
  %refs = load <8 x ptr addrspace(1)>, ptr addrspace(1) %obj, align 64
  store <8 x ptr addrspace(1)> %refs, ptr %dst, align 8
  ret void
}

; CHECK-LABEL: define void @store_heap(
; CHECK: load <2 x ptr addrspace(1)>, ptr %src
; CHECK-NOT: store <2 x ptr addrspace(1)>
; CHECK: extractelement <2 x ptr addrspace(1)> %refs, i64 0
; CHECK-NEXT: extractelement <2 x ptr addrspace(1)> %refs, i64 1
; CHECK: call {{.*}}@CJ_MCC_{{.*}}(
; CHECK: getelementptr i8, ptr addrspace(1) %field, i64 8
; CHECK: call {{.*}}@CJ_MCC_{{.*}}(
; CHECK: ret void
define void @store_heap(ptr addrspace(1) %obj, ptr %src) "frame-pointer"="all" gc "cangjie" {
  %refs = load <2 x ptr addrspace(1)>, ptr %src, align 8
  %field = getelementptr i8, ptr addrspace(1) %obj, i64 24
  store <2 x ptr addrspace(1)> %refs, ptr addrspace(1) %field, align 8
  ret void
}

; Only the enabled lanes of a masked access may touch memory.
; CHECK-LABEL: define void @masked_load(
; CHECK-NOT: @llvm.masked.load
; CHECK: [[OLD0:%.*]] = extractelement <2 x ptr addrspace(1)> %old, i64 0
; CHECK: [[ACTIVE0:%.*]] = extractelement <2 x i1> %mask, i64 0
; CHECK: [[OLD1:%.*]] = extractelement <2 x ptr addrspace(1)> %old, i64 1
; CHECK: [[ACTIVE1:%.*]] = extractelement <2 x i1> %mask, i64 1
; CHECK: br i1 [[ACTIVE0]],
; CHECK: !cj.colored.value
; CHECK: [[REF0:%.*]] = phi ptr addrspace(1) [ %{{.*}}, %{{.*}} ], [ [[OLD0]], %{{.*}} ]
; CHECK: br i1 [[ACTIVE1]],
; CHECK: !cj.colored.value
; CHECK: [[REF1:%.*]] = phi ptr addrspace(1) [ %{{.*}}, %{{.*}} ], [ [[OLD1]], %{{.*}} ]
; CHECK: insertelement <2 x ptr addrspace(1)> poison, ptr addrspace(1) [[REF0]], i64 0
; CHECK: insertelement <2 x ptr addrspace(1)> {{.*}}, ptr addrspace(1) [[REF1]], i64 1
; CHECK: ret void
define void @masked_load(ptr %dst, ptr addrspace(1) %obj, <2 x i1> %mask, <2 x ptr addrspace(1)> %old) "frame-pointer"="all" gc "cangjie" {
  %refs = call <2 x ptr addrspace(1)> @llvm.masked.load.v2p1.p1(ptr addrspace(1) align 8 %obj, <2 x i1> %mask, <2 x ptr addrspace(1)> %old)
  store <2 x ptr addrspace(1)> %refs, ptr %dst, align 8
  ret void
}

; CHECK-LABEL: define void @masked_store(
; CHECK-NOT: @llvm.masked.store
; CHECK: extractelement <4 x ptr addrspace(1)> %refs, i64 0
; CHECK: extractelement <4 x ptr addrspace(1)> %refs, i64 3
; CHECK-NOT: getelementptr i8, ptr addrspace(1) %obj, i64 {{8|16}}
; CHECK: getelementptr i8, ptr addrspace(1) %obj, i64 24
; CHECK: ret void
define void @masked_store(ptr addrspace(1) %obj, <4 x ptr addrspace(1)> %refs) "frame-pointer"="all" gc "cangjie" {
  call void @llvm.masked.store.v4p1.p1(<4 x ptr addrspace(1)> %refs, ptr addrspace(1) align 8 %obj, <4 x i1> <i1 true, i1 false, i1 false, i1 true>)
  ret void
}

; Rewriting a load replaces the vector used by later heap accesses. Those
; accesses must take their lanes from the newly assembled vector.
; CHECK-LABEL: define void @copy_heap(
; CHECK-COUNT-2: !cj.colored.value
; CHECK: [[COPY:%.*]] = insertelement <2 x ptr addrspace(1)> %{{.*}}, ptr addrspace(1) %{{.*}}, i64 1
; CHECK-NEXT: [[LO:%.*]] = extractelement <2 x ptr addrspace(1)> [[COPY]], i64 0
; CHECK-NEXT: [[HI:%.*]] = extractelement <2 x ptr addrspace(1)> [[COPY]], i64 1
; CHECK: @CJ_MCC_WriteRefField_Strong(ptr addrspace(1) [[LO]],
; CHECK: @CJ_MCC_WriteRefField_Strong(ptr addrspace(1) [[HI]],
define void @copy_heap(ptr addrspace(1) %dst, ptr addrspace(1) %src) "frame-pointer"="all" gc "cangjie" {
  %refs = load <2 x ptr addrspace(1)>, ptr addrspace(1) %src, align 8
  store <2 x ptr addrspace(1)> %refs, ptr addrspace(1) %dst, align 8
  ret void
}

; CHECK-LABEL: define void @copy_masked(
; CHECK-COUNT-2: !cj.colored.value
; CHECK: [[MASKED:%.*]] = insertelement <2 x ptr addrspace(1)> %{{.*}}, ptr addrspace(1) %{{.*}}, i64 1
; CHECK: [[LO:%.*]] = extractelement <2 x ptr addrspace(1)> [[MASKED]], i64 0
; CHECK: [[HI:%.*]] = extractelement <2 x ptr addrspace(1)> [[MASKED]], i64 1
; CHECK: @CJ_MCC_WriteRefField_Strong(ptr addrspace(1) [[LO]],
; CHECK: @CJ_MCC_WriteRefField_Strong(ptr addrspace(1) [[HI]],
define void @copy_masked(ptr addrspace(1) %dst, ptr addrspace(1) %src, <2 x i1> %mask) "frame-pointer"="all" gc "cangjie" {
  %refs = call <2 x ptr addrspace(1)> @llvm.masked.load.v2p1.p1(ptr addrspace(1) align 8 %src, <2 x i1> %mask, <2 x ptr addrspace(1)> poison)
  call void @llvm.masked.store.v2p1.p1(<2 x ptr addrspace(1)> %refs, ptr addrspace(1) align 8 %dst, <2 x i1> %mask)
  ret void
}

; The masked-off second lane must come from the first load.
; CHECK-LABEL: define void @load_passthru(
; CHECK-COUNT-2: !cj.colored.value
; CHECK: [[OLD:%.*]] = insertelement <2 x ptr addrspace(1)> %{{.*}}, ptr addrspace(1) %{{.*}}, i64 1
; CHECK: [[KEEP:%.*]] = extractelement <2 x ptr addrspace(1)> [[OLD]], i64 1
; CHECK: load ptr addrspace(1), ptr addrspace(1) %other, align 8, !cj.colored.value
; CHECK-NOT: !cj.colored.value
; CHECK: insertelement <2 x ptr addrspace(1)> %{{.*}}, ptr addrspace(1) [[KEEP]], i64 1
define void @load_passthru(ptr %dst, ptr addrspace(1) %src, ptr addrspace(1) %other) "frame-pointer"="all" gc "cangjie" {
  %old = load <2 x ptr addrspace(1)>, ptr addrspace(1) %src, align 8
  %refs = call <2 x ptr addrspace(1)> @llvm.masked.load.v2p1.p1(ptr addrspace(1) align 8 %other, <2 x i1> <i1 true, i1 false>, <2 x ptr addrspace(1)> %old)
  store <2 x ptr addrspace(1)> %refs, ptr %dst, align 8
  ret void
}

; CHECK-LABEL: define void @load_static(
; CHECK-NOT: load <2 x ptr addrspace(1)>
; CHECK-COUNT-2: insertelement <2 x ptr addrspace(1)>
; CHECK: ret void
define void @load_static(ptr %dst) "frame-pointer"="all" gc "cangjie" {
  %refs = load <2 x ptr addrspace(1)>, ptr addrspace(1) addrspacecast (ptr @static to ptr addrspace(1)), align 8
  store <2 x ptr addrspace(1)> %refs, ptr %dst, align 8
  ret void
}

; CHECK-LABEL: define void @copy_stack(
; CHECK: load <2 x ptr addrspace(1)>, ptr %src
; CHECK-NEXT: store <2 x ptr addrspace(1)> {{.*}}, ptr %dst
define void @copy_stack(ptr %dst, ptr %src) "frame-pointer"="all" gc "cangjie" {
  %refs = load <2 x ptr addrspace(1)>, ptr %src, align 8
  store <2 x ptr addrspace(1)> %refs, ptr %dst, align 8
  ret void
}

; CHECK-LABEL: define void @load_alloca(
; CHECK: load volatile <2 x ptr addrspace(1)>, ptr addrspace(1) %slot
; CHECK-NEXT: store <2 x ptr addrspace(1)> {{.*}}, ptr %dst
define void @load_alloca(ptr %dst) "frame-pointer"="all" gc "cangjie" {
  %frame = alloca [2 x ptr addrspace(1)], align 8
  %slot = addrspacecast ptr %frame to ptr addrspace(1)
  %refs = load volatile <2 x ptr addrspace(1)>, ptr addrspace(1) %slot, align 8
  store <2 x ptr addrspace(1)> %refs, ptr %dst, align 8
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
