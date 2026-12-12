; RUN: llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s
; RUN: sed 's/; POLL //' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; BYPASS //' %s | llc --cangjie-pipeline -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=KEEP

target triple = "x86_64-unknown-linux-gnu"

; Each slow edge must refresh the mask, and a possibly aliasing second
; slot still needs its own colored load. Reject a call or a bypass edge.
; CHECK-LABEL: define ptr addrspace(1) @guarded(
; CHECK: %cj.loadbadmask = load i64
; CHECK: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: %cj.loadbadmask.slow = load i64
; CHECK: call {{.*}}@CJ_MCC_ReadRefField
; CHECK: %cj.loadbadmask.slow{{[0-9]+}} = load i64
; CHECK: %cj.loadbadmask.epoch = phi i64
; CHECK: second:
; CHECK: load ptr addrspace(1), ptr addrspace(1) %b
; CHECK-NOT: cj.loadbadmask{{[0-9]*}} = load
; CHECK: and i64 {{.*}}, %cj.loadbadmask.epoch
; KEEP-LABEL: define ptr addrspace(1) @guarded(
; KEEP: %cj.loadbadmask = load i64
; KEEP-NOT: %cj.loadbadmask.epoch
; KEEP: second:
; KEEP: %cj.loadbadmask{{[0-9]+}} = load i64
define ptr addrspace(1) @guarded(ptr addrspace(1) %a, ptr addrspace(1) %b, i1 %skip, i1 %ok) gc "cangjie" {
entry:
  ; BYPASS br i1 %skip, label %second, label %first
  ; BYPASS first:
  %x = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %a, ptr addrspace(1) %a)
  %null = icmp eq ptr addrspace(1) %x, null
  br i1 %null, label %exit, label %guard

guard:
  ; POLL call void @poll()
  br i1 %ok, label %second, label %exit

second:
  %y = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %b, ptr addrspace(1) %b)
  ret ptr addrspace(1) %y

exit:
  ret ptr addrspace(1) null
}

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @poll()
