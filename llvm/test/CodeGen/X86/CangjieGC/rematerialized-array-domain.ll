; RUN: llc --cangjie-pipeline -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 | FileCheck %s
; RUN: sed 's/%obj, i64 1$/%obj, i64 -1/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%obj, i64 1$/%other, i64 1/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%obj, i64 1$/%obj, i64 9223372036854775807/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%obj, i64 1$/%obj, i64 %j/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed -e 's/; ESCAPE //' -e '/^  %remat =/s/%obj/%moved/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP

target triple = "x86_64-unknown-linux-gnu"

; GC rewriting can rematerialize a payload pointer for each array access.
; Match the complete payload computation. Sharing the object's domain with
; the non-inbounds payload would be unsafe.
; CHECK-LABEL: define ptr addrspace(1) @pair(
; CHECK: load i64, ptr @g_cjHeapRangeStart
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: br i1 %cj.inheap.known
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: ret ptr addrspace(1)
; KEEP-LABEL: define ptr addrspace(1) @pair(
; KEEP: load i64, ptr @g_cjHeapRangeStart
; KEEP: load i64, ptr @g_cjHeapRangeStart
; KEEP: ret ptr addrspace(1)
define ptr addrspace(1) @pair(ptr addrspace(1) %obj, ptr addrspace(1) %other, i64 %i, i64 %j) gc "cangjie" {
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i64 1 ; first
  %p = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %i
  %x = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %p)
  ; ESCAPE %moved = call ptr addrspace(1) @safepoint(ptr addrspace(1) %obj)
  %remat = getelementptr ptr, ptr addrspace(1) %obj, i64 1
  %q = getelementptr inbounds ptr, ptr addrspace(1) %remat, i64 %j
  %y = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %q)
  %empty = icmp eq ptr addrspace(1) %x, null
  %r = select i1 %empty, ptr addrspace(1) %y, ptr addrspace(1) %x
  ret ptr addrspace(1) %r
}
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare ptr addrspace(1) @safepoint(ptr addrspace(1))
