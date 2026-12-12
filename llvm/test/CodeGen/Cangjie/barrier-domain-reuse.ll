; REQUIRES: x86-registered-target
; RUN: llc --cangjie-pipeline -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 | FileCheck %s
; RUN: llc --cangjie-pipeline -print-after=cj-barrier-lowering -print-module-scope -filter-print-funcs=reuse_read_store -o /dev/null %s 2>&1 | FileCheck %s --check-prefix=PROF
; RUN: llc --cangjie-pipeline -cj-barrier-domain-reuse=false -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 | FileCheck %s --check-prefix=OFF
target triple = "x86_64-unknown-linux-gnu"

; An allocation is wholly inside or wholly outside the ZGC reservations, so a
; dominating access to the same object decides the slot domain for the slots
; reached from the same pointer through bitcasts and inbounds GEPs. A class
; receiver is not a heap proof (stack-promoted objects cross calls), so the
; first access keeps its run-time test and only the followers drop theirs.

@native_pair = external addrspace(1) global { i8 addrspace(1)*, i8 addrspace(1)* }

; Two fields of one object in one block: one table probe, and the second
; barrier also takes its mask from the first through the join phi.
; CHECK-LABEL: define i8 addrspace(1)* @reuse_read_read(
; CHECK: %cj.read.inheap.first.start = load i64
; CHECK-NOT: %cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK: br i1 %cj.read.inheap.first.hit, label %loadFast{{[0-9]*}}, label %cj.read.inheap.scan{{[0-9]*}}, !prof ![[BW:[0-9]+]]
; CHECK: br i1 {{.*}}, label %gcNoMarked, label %gcMarked, !prof ![[BW]]
; CHECK: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: call {{.*}}@CJ_MCC_ReadRefField
; CHECK: %cj.inheap.known = phi i1 {{.*}}false
; CHECK-NOT: %cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK: br i1 %cj.inheap.known, label %loadFast{{[0-9]*}}, label %loadAccessor{{[0-9]*}}, !prof ![[BW]]
; CHECK-NOT: @g_cjHeapRange
; PROF-LABEL: define i8 addrspace(1)* @reuse_read_read(
; PROF: br i1 %cj.inheap.known, label %loadFast{{[0-9]*}}, label %loadAccessor{{[0-9]*}}, !prof ![[PROF_BW:[0-9]+]]
; OFF-LABEL: define i8 addrspace(1)* @reuse_read_read(
; OFF-NOT: cj.inheap.known
; OFF: %cj.read.inheap.first.start = load i64
; OFF-NOT: cj.inheap.known
; OFF: %cj.read.inheap.first.start{{[0-9]+}} = load
; OFF-NOT: cj.inheap.known
define i8 addrspace(1)* @reuse_read_read(i8 addrspace(1)* %obj) gc "cangjie" {
entry:
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  %x = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a)
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %b)
  %e = icmp eq i8 addrspace(1)* %x, null
  %r = select i1 %e, i8 addrspace(1)* %y, i8 addrspace(1)* %x
  ret i8 addrspace(1)* %r
}

; CHECK-LABEL: define i8 addrspace(1)* @mask_reused_in_block(
; CHECK: cj.loadbadmask.epoch = phi
define i8 addrspace(1)* @mask_reused_in_block(i8 addrspace(1)* %obj) gc "cangjie" {
entry:
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  %x = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a)
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %b)
  %e = icmp eq i8 addrspace(1)* %x, null
  %r = select i1 %e, i8 addrspace(1)* %y, i8 addrspace(1)* %x
  ret i8 addrspace(1)* %r
}

; A store reuses the decision of a dominating read of the same object and
; keeps its accessor arm for plain storage.
; CHECK-LABEL: define void @reuse_read_store(
; CHECK: %cj.read.inheap.first.start = load i64
; CHECK-NOT: cj.store.inheap
; CHECK: br i1 %cj.read.inheap.first.hit, label %loadFast{{[0-9]*}}, label %cj.read.inheap.scan{{[0-9]*}}, !prof ![[BW:[0-9]+]]
; CHECK: %cj.inheap.known = phi i1 {{.*}}false
; CHECK-NOT: cj.store.inheap
; CHECK: br i1 %cj.inheap.known, label %storeFast{{[0-9]*}}, label %storeAccessor{{[0-9]*}}, !prof ![[BW]]
; CHECK-NOT: cj.store.inheap
; CHECK: storeAccessor{{[0-9]*}}:
; CHECK-NOT: @g_cjHeapRange
; PROF-LABEL: define void @reuse_read_store(
; PROF: br i1 %cj.inheap.known, label %storeFast{{[0-9]*}}, label %storeAccessor{{[0-9]*}}, !prof ![[PROF_BW]]
; PROF: ![[PROF_BW]] = !{!"branch_weights", i32 2000, i32 1}
; OFF-LABEL: define void @reuse_read_store(
; OFF: %cj.read.inheap.first.start = load i64
; OFF: %cj.store.inheap.first.start = load i64
define void @reuse_read_store(i8 addrspace(1)* %obj) gc "cangjie" {
entry:
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  %x = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %x, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %b, i32 1)
  ret void
}

; A read reuses the decision of a dominating store.
; CHECK-LABEL: define i8 addrspace(1)* @reuse_store_read(
; CHECK: %cj.store.inheap.first.start = load i64
; CHECK-NOT: cj.read.inheap
; CHECK: br i1 %cj.store.inheap.first.hit, label %storeFast{{[0-9]*}}, label %cj.store.inheap.scan{{[0-9]*}}, !prof ![[BW:[0-9]+]]
; CHECK: %cj.inheap.known = phi i1 {{.*}}false
; CHECK-NOT: cj.read.inheap
; CHECK: br i1 %cj.inheap.known, label %loadFast{{[0-9]*}}, label %loadAccessor{{[0-9]*}}, !prof ![[BW]]
; CHECK-NOT: @g_cjHeapRange
; OFF-LABEL: define i8 addrspace(1)* @reuse_store_read(
; OFF: %cj.store.inheap.first.start = load i64
; OFF: %cj.read.inheap.first.start = load i64
define i8 addrspace(1)* @reuse_store_read(i8 addrspace(1)* %obj, i8 addrspace(1)* %v) gc "cangjie" {
entry:
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %v, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a, i32 1)
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %b)
  ret i8 addrspace(1)* %y
}

; The leader dominates a follower in another block.
; CHECK-LABEL: define i8 addrspace(1)* @reuse_cross_block(
; CHECK: %cj.read.inheap.first.start = load i64
; CHECK-NOT: %cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK: %cj.inheap.known = phi i1 {{.*}}false
; CHECK-NOT: %cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK: then:
; CHECK-NOT: @g_cjHeapRange
; CHECK: br i1 %cj.inheap.known, label %loadFast{{[0-9]*}}, label %loadAccessor{{[0-9]*}}, !prof !{{[0-9]+}}
; CHECK-NOT: @g_cjHeapRange
define i8 addrspace(1)* @reuse_cross_block(i8 addrspace(1)* %obj, i1 %c) gc "cangjie" {
entry:
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  %x = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a)
  br i1 %c, label %then, label %exit
then:
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %b)
  br label %exit
exit:
  %r = phi i8 addrspace(1)* [ %x, %entry ], [ %y, %then ]
  ret i8 addrspace(1)* %r
}

; A frontend-proven leader proves the follower statically: no probe, no
; decision phi and no accessor arm remain.
; CHECK-LABEL: define i8 addrspace(1)* @static_leader_proves_follower(
; CHECK-NOT: @g_cjHeapRange
; CHECK-NOT: cj.inheap.known
; CHECK-NOT: loadAccessor
; CHECK: ret i8 addrspace(1)*
; OFF-LABEL: define i8 addrspace(1)* @static_leader_proves_follower(
; OFF: %cj.read.inheap.first.start = load i64
; OFF: loadAccessor
define i8 addrspace(1)* @static_leader_proves_follower(i8 addrspace(1)* %obj) gc "cangjie" {
entry:
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  %x = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a), !cj.heap.slot !0
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %b)
  %e = icmp eq i8 addrspace(1)* %x, null
  %r = select i1 %e, i8 addrspace(1)* %y, i8 addrspace(1)* %x
  ret i8 addrspace(1)* %r
}

; The domain of one SSA address is not GC state and survives the call; the
; carrier and the mask are GC state and are loaded again after it.
; CHECK-LABEL: define i8 addrspace(1)* @domain_kept_mask_reloaded_across_call(
; CHECK: %cj.read.inheap.first.start = load i64
; CHECK-NOT: %cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK: call void @ordinary()
; CHECK-NOT: @g_cjHeapRange
; CHECK: br i1 %cj.inheap.known, label %loadFast{{[0-9]*}}, label %loadAccessor{{[0-9]*}}, !prof !{{[0-9]+}}
; CHECK-NOT: @g_cjHeapRange
; CHECK: call i8* asm
; CHECK: cj.loadbadmask{{[0-9]*}} = load i64
define i8 addrspace(1)* @domain_kept_mask_reloaded_across_call(i8 addrspace(1)* %obj) gc "cangjie" {
entry:
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  %x = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a)
  call void @ordinary()
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %b)
  %e = icmp eq i8 addrspace(1)* %x, null
  %r = select i1 %e, i8 addrspace(1)* %y, i8 addrspace(1)* %x
  ret i8 addrspace(1)* %r
}

; Negative controls: each access below keeps its own run-time test.

; Different objects.
; CHECK-LABEL: define i8 addrspace(1)* @no_reuse_different_objects(
; CHECK: %cj.read.inheap.first.start = load i64
; CHECK: %cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK-NOT: cj.inheap.known
define i8 addrspace(1)* @no_reuse_different_objects(i8 addrspace(1)* %obj, i8 addrspace(1)* %other) gc "cangjie" {
entry:
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr inbounds i8, i8 addrspace(1)* %other, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  %x = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a)
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %other, i8 addrspace(1)* addrspace(1)* %b)
  %e = icmp eq i8 addrspace(1)* %x, null
  %r = select i1 %e, i8 addrspace(1)* %y, i8 addrspace(1)* %x
  ret i8 addrspace(1)* %r
}

; The earlier access does not dominate.
; CHECK-LABEL: define i8 addrspace(1)* @no_reuse_not_dominated(
; CHECK: %cj.read.inheap.first.start = load i64
; CHECK: %cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK-NOT: cj.inheap.known
define i8 addrspace(1)* @no_reuse_not_dominated(i8 addrspace(1)* %obj, i1 %c) gc "cangjie" {
entry:
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  br i1 %c, label %then, label %merge
then:
  %x0 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a)
  br label %merge
merge:
  %x = phi i8 addrspace(1)* [ %x0, %then ], [ null, %entry ]
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %b)
  %e = icmp eq i8 addrspace(1)* %x, null
  %r = select i1 %e, i8 addrspace(1)* %y, i8 addrspace(1)* %x
  ret i8 addrspace(1)* %r
}

; A non-inbounds GEP may leave the object.
; CHECK-LABEL: define i8 addrspace(1)* @no_reuse_non_inbounds(
; CHECK: %cj.read.inheap.first.start = load i64
; CHECK: %cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK-NOT: cj.inheap.known
define i8 addrspace(1)* @no_reuse_non_inbounds(i8 addrspace(1)* %obj) gc "cangjie" {
entry:
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr i8, i8 addrspace(1)* %obj, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  %x = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a)
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %b)
  %e = icmp eq i8 addrspace(1)* %x, null
  %r = select i1 %e, i8 addrspace(1)* %y, i8 addrspace(1)* %x
  ret i8 addrspace(1)* %r
}

; A select may name another object.
; CHECK-LABEL: define i8 addrspace(1)* @no_reuse_through_select(
; CHECK: %cj.read.inheap.first.start = load i64
; CHECK: %cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK-NOT: cj.inheap.known
define i8 addrspace(1)* @no_reuse_through_select(i8 addrspace(1)* %obj, i8 addrspace(1)* %other, i1 %c) gc "cangjie" {
entry:
  %mixed = select i1 %c, i8 addrspace(1)* %obj, i8 addrspace(1)* %other
  %a.raw = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %a = bitcast i8 addrspace(1)* %a.raw to i8 addrspace(1)* addrspace(1)*
  %b.raw = getelementptr inbounds i8, i8 addrspace(1)* %mixed, i64 16
  %b = bitcast i8 addrspace(1)* %b.raw to i8 addrspace(1)* addrspace(1)*
  %x = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %a)
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %mixed, i8 addrspace(1)* addrspace(1)* %b)
  %e = icmp eq i8 addrspace(1)* %x, null
  %r = select i1 %e, i8 addrspace(1)* %y, i8 addrspace(1)* %x
  ret i8 addrspace(1)* %r
}

; A lone stack slot is still classified at run time.
; CHECK-LABEL: define i8 addrspace(1)* @stack_slot_keeps_check(
; CHECK: %cj.read.inheap.first.start = load i64
; CHECK: loadAccessor
; CHECK-NOT: cj.inheap.known
define i8 addrspace(1)* @stack_slot_keeps_check(i8 addrspace(1)* %base) gc "cangjie" {
entry:
  %p = alloca i8 addrspace(1)*
  %slot = addrspacecast i8 addrspace(1)** %p to i8 addrspace(1)* addrspace(1)*
  %r = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot)
  ret i8 addrspace(1)* %r
}

; Constant addresses are never keys: both global slots keep their test.
; CHECK-LABEL: define i8 addrspace(1)* @global_slots_keep_check(
; CHECK: %cj.read.inheap.first.start = load i64
; CHECK: %cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK-NOT: cj.inheap.known
define i8 addrspace(1)* @global_slots_keep_check(i8 addrspace(1)* %base) gc "cangjie" {
entry:
  %x = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* getelementptr inbounds ({ i8 addrspace(1)*, i8 addrspace(1)* }, { i8 addrspace(1)*, i8 addrspace(1)* } addrspace(1)* @native_pair, i64 0, i32 0))
  %y = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* getelementptr inbounds ({ i8 addrspace(1)*, i8 addrspace(1)* }, { i8 addrspace(1)*, i8 addrspace(1)* } addrspace(1)* @native_pair, i64 0, i32 1))
  %e = icmp eq i8 addrspace(1)* %x, null
  %r = select i1 %e, i8 addrspace(1)* %y, i8 addrspace(1)* %x
  ret i8 addrspace(1)* %r
}

declare void @ordinary()
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
!0 = !{}
