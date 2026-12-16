; REQUIRES: x86-registered-target
; llvm.cj.get.vtable.func is pure (readnone, willreturn, not speculatable) and
; at -O2 it is only lowered after the main scalar/loop pipeline, so
; EarlyCSE/GVN CSE repeated lookups and LICM hoists guaranteed-to-execute
; lookups, while CJ_MCC_UpdateVMT (the slow path) is never treated as pure.
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each -S %s \
; RUN:   | FileCheck %s --check-prefixes=IR,O2 --implicit-check-not="call ptr @llvm.cj.get.vtable.func"
; RUN: opt --cangjie-pipeline -cangjie-lto -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each -S %s \
; RUN:   | FileCheck %s --check-prefixes=IR --implicit-check-not="call ptr @llvm.cj.get.vtable.func"
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' %s \
; RUN:   | llc -mtriple=x86_64-unknown-linux-gnu -O2 -o /dev/null

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@A.ti = external global %TypeInfo #0

declare ptr @llvm.cj.get.vtable.func(ptr, i64, i64, ptr)
declare void @use(i64) #1
declare i1 @cond(i64) #1

; Positive 1: two virtual calls on the same receiver share one lookup and one
; UpdateVMT slow path.
; IR-LABEL: define void @cse_same_receiver(
; IR: call void @CJ_MCC_UpdateVMT(
; IR-NOT: call void @CJ_MCC_UpdateVMT(
; IR: ret void
define void @cse_same_receiver(ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %ti = load ptr, ptr addrspace(1) %obj, align 8, !invariant.load !2
  %fn1 = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 1, i64 2, ptr @A.ti), !IntroType !0, !objType !1
  %r1 = call i64 %fn1(ptr addrspace(1) %obj)
  call void @use(i64 %r1)
  %fn2 = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 1, i64 2, ptr @A.ti), !IntroType !0, !objType !1
  %r2 = call i64 %fn2(ptr addrspace(1) %obj)
  call void @use(i64 %r2)
  ret void
}

; Positive 2: loop-invariant non-null receiver; the vtable lookup, the
; UpdateVMT fast-path check and the func-table loads all land before the hot
; loop, which keeps only the indirect call.
; IR-LABEL: define void @hoist_loop_invariant(
; IR: call void @CJ_MCC_UpdateVMT(ptr %ti, ptr {{(nonnull )?}}@A.ti, ptr %{{[0-9]+}})
; IR: load ptr, ptr %{{[0-9]+}}, align 8
; IR: load ptr, ptr %{{[0-9]+}}, align 8
; IR: {{^}}loop:
; IR-NOT: @CJ_MCC_UpdateVMT
; IR-NOT: load
; IR-NOT: vmt.flag
; IR: {{^}}exit:
define void @hoist_loop_invariant(ptr addrspace(1) nonnull %obj, i64 %n) gc "cangjie" {
entry:
  %ti = load ptr, ptr addrspace(1) %obj, align 8, !invariant.load !2
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 1, i64 2, ptr @A.ti), !IntroType !0, !objType !1
  %r = call i64 %fn(ptr addrspace(1) %obj)
  call void @use(i64 %r)
  %next = add nuw nsw i64 %i, 1
  %done = icmp uge i64 %next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; Safety 1: the slow path survives O2 (it is not readnone) and the func-table
; loads stay below it.
; IR-LABEL: define i64 @slow_path_kept(
; O2: vmt.slow:
; IR: call void @CJ_MCC_UpdateVMT(ptr %ti, ptr {{(nonnull )?}}@A.ti, ptr %[[EXT:[0-9]+]])
; O2: vmt.cont:
; IR: getelementptr { i32, i8, i8, i16, ptr, ptr, ptr, ptr }, ptr %[[EXT]], i64 0, i32 7
; IR-NEXT: load ptr, ptr %{{[0-9]+}}, align 8
; IR: load ptr, ptr %{{[0-9]+}}, align 8
; IR: ret i64
define i64 @slow_path_kept(ptr %ti, ptr addrspace(1) %obj) gc "cangjie" {
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 1, i64 2, ptr @A.ti), !IntroType !0, !objType !1
  %r = call i64 %fn(ptr addrspace(1) %obj)
  ret i64 %r
}

; Safety 2: a receiver only valid under a loop-variant guard is not
; speculated into the preheader.
; IR-LABEL: define void @guarded_not_speculated(
; IR-NOT: @CJ_MCC_UpdateVMT
; IR: @cond
; IR: {{^}}then:
; IR: call void @CJ_MCC_UpdateVMT(
; IR: ret void
define void @guarded_not_speculated(ptr %ti, ptr addrspace(1) %obj, i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %c = call i1 @cond(i64 %i)
  br i1 %c, label %then, label %latch
then:
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 1, i64 2, ptr @A.ti), !IntroType !0, !objType !1
  %r = call i64 %fn(ptr addrspace(1) %obj)
  call void @use(i64 %r)
  br label %latch
latch:
  %next = add nuw nsw i64 %i, 1
  %done = icmp uge i64 %next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; The deferred lowering must not make the slow path pure.
; IR: declare void @CJ_MCC_UpdateVMT(ptr, ptr, ptr) #[[UV:[0-9]+]]
; IR-NOT: attributes #[[UV]] = { {{.*}}readnone
; IR-NOT: attributes #[[UV]] = { {{.*}}willreturn

attributes #0 = { "CFileKlass" }
attributes #1 = { nounwind willreturn }
!0 = !{!"A"}
!1 = !{!"A.ti"}
!2 = !{}
