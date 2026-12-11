; RUN: llc --cangjie-pipeline -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 | FileCheck %s
target triple = "x86_64-unknown-linux-gnu"

@root = global ptr addrspace(1) null

; CHECK-LABEL: define ptr addrspace(1) @from_static(
; CHECK-NOT: @g_cjHeapRange
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @from_static() gc "cangjie" {
  %obj = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @root)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %weak = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %obj, ptr addrspace(1) %field)
  %result = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %weak, ptr addrspace(1) %weak)
  ret ptr addrspace(1) %result
}

; CHECK-LABEL: define ptr addrspace(1) @from_tagged(
; CHECK-NOT: @g_cjHeapRange
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @from_tagged(ptr addrspace(1) %obj, ptr addrspace(1) %slot) gc "cangjie" {
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot), !cj.heap.slot !0
  %child = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %r, ptr addrspace(1) %r)
  ret ptr addrspace(1) %child
}

; CHECK-LABEL: define ptr addrspace(1) @tagged_address(
; CHECK-NOT: @g_cjHeapRange
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @tagged_address(ptr addrspace(1) %obj, i64 %offset) gc "cangjie" {
  %slot = getelementptr i8, ptr addrspace(1) %obj, i64 %offset, !cj.heap.slot !0
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot)
  %child = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %r, ptr addrspace(1) %r)
  ret ptr addrspace(1) %child
}

; PEA can promote both the holder and the object stored in it. A generic
; read from that holder must preserve the accessor arm at both levels.
; CHECK-LABEL: define ptr addrspace(1) @stack_pair(
; CHECK: @g_cjHeapRangeStart
; CHECK: = sub i64
; CHECK: = sub i64
; CHECK: icmp ult i64
; CHECK: @g_cjHeapRangeStart
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @stack_pair() gc "cangjie" {
  %holder = alloca ptr addrspace(1)
  %child = alloca ptr addrspace(1)
  %obj = addrspacecast ptr %holder to ptr addrspace(1)
  %value = addrspacecast ptr %child to ptr addrspace(1)
  store ptr addrspace(1) null, ptr %child
  store ptr addrspace(1) %value, ptr %holder
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %obj), !cj.heap.slot !0
  %result = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %r, ptr addrspace(1) %r)
  ret ptr addrspace(1) %result
}

; A non-inbounds field offset within a known extent and a loop-varying
; inbounds index refer to the same allocation. Probe once on loop entry.
; CHECK-LABEL: define ptr addrspace(1) @bounded_loop(
; CHECK: @g_cjHeapRangeStart
; CHECK: loop:
; CHECK-NOT: @g_cjHeapRange
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @bounded_loop(ptr addrspace(1) dereferenceable(72) %obj, i64 %n) gc "cangjie" {
entry:
  %array = getelementptr i8, ptr addrspace(1) %obj, i64 8
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %slot = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %array, i64 %i
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot)
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret ptr addrspace(1) %r
}

; A peeled prefix and its loop share register pressure. Keep directly
; comparable bounds for fresh x86 checks on these independent slots.
; CHECK-LABEL: define ptr addrspace(1) @multiple_access_loop(
; CHECK: icmp uge i64
; CHECK: icmp ult i64
; CHECK: loop:
; CHECK: icmp uge i64
; CHECK: icmp ult i64
define ptr addrspace(1) @multiple_access_loop(ptr addrspace(1) %slot, ptr addrspace(1) %array, i64 %n) gc "cangjie" {
entry:
  %first = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %slot, ptr addrspace(1) %slot)
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %addr = getelementptr i8, ptr addrspace(1) %array, i64 %i
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %array, ptr addrspace(1) %addr)
  %next = add i64 %i, 8
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop
exit:
  %cond = icmp eq ptr addrspace(1) %r, null
  %result = select i1 %cond, ptr addrspace(1) %first, ptr addrspace(1) %r
  ret ptr addrspace(1) %result
}

declare ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr)
declare ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1), ptr addrspace(1))
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
!0 = !{}
