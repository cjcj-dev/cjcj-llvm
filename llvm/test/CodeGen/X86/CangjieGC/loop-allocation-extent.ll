; RUN: llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s
; RUN: sed 's/%moved, %loop/null, %loop/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%moved, %loop/@static, %loop/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%moved, %loop/%other, %loop/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%obj, i64 8$/%obj, i64 24/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%obj, i64 8$/%obj, i64 -8/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%obj, i64 8$/%obj, i64 9223372036854775807/' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%moved, %loop/%chosen, %loop/;s/; MIX //' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP

target triple = "x86_64-unknown-linux-gnu"
@static = addrspace(1) global [24 x i8] zeroinitializer

; Only the extent survives a safepoint. Keep both colored loads, even
; when the second one reads the same field after a possible mutation.
; CHECK-LABEL: define ptr addrspace(1) @again(
; CHECK: loop:
; CHECK-NOT: @g_cjHeapRange
; CHECK: load ptr addrspace(1), ptr addrspace(1) %slot
; CHECK: cj.loadbadmask = load
; CHECK: @llvm.cj.gc.statepoint
; CHECK: %moved = call {{.*}}@llvm.cj.gc.relocate
; CHECK-NOT: @g_cjHeapRange
; CHECK: load ptr addrspace(1), ptr addrspace(1) %after
; CHECK: cj.loadbadmask{{[0-9]+}} = load
; CHECK: ret ptr addrspace(1)
; KEEP-LABEL: define ptr addrspace(1) @again(
; KEEP: @g_cjHeapRangeStart
; KEEP: @CJ_MCC_ReadRefField
define ptr addrspace(1) @again(ptr %type, ptr addrspace(1) %other, i1 %repeat) gc "cangjie" {
entry:
  %alloc = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewObject, i32 2, i32 0, ptr %type, i32 24)
  %heap = call ptr addrspace(1) @llvm.cj.gc.result.p1(token %alloc)
  br label %loop

loop:
  %obj = phi ptr addrspace(1) [ %heap, %entry ], [ %moved, %loop ]
  %slot = getelementptr i8, ptr addrspace(1) %obj, i64 8
  %first = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot)
  %sp = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, ptr elementtype(void (ptr addrspace(1))) @mutate, i32 1, i32 0, ptr addrspace(1) %first) [ "gc-live"(ptr addrspace(1) %obj) ]
  %moved = call ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %sp, i32 0, i32 0)
  %after = getelementptr i8, ptr addrspace(1) %moved, i64 8
  %second = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %moved, ptr addrspace(1) %after)
  ; MIX %chosen = select i1 %repeat, ptr addrspace(1) %moved, ptr addrspace(1) %other
  br i1 %repeat, label %loop, label %exit

exit:
  ret ptr addrspace(1) %second
}

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare token @llvm.cj.gc.statepoint(...)
declare ptr addrspace(1) @llvm.cj.gc.result.p1(token)
declare ptr addrspace(1) @llvm.cj.gc.relocate.p1(token, i32 immarg, i32 immarg)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @mutate(ptr addrspace(1))
