; REQUIRES: aarch64-registered-target
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -O0 -verify-machineinstrs -print-after=cj-barrier-lowering -print-module-scope -filter-print-funcs=site_write -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=IR
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -O2 -verify-machineinstrs -print-after=cj-barrier-lowering -print-module-scope -filter-print-funcs=site_write -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=IR
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -O0 -verify-machineinstrs < %s | FileCheck %s --check-prefix=X64
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -O2 -verify-machineinstrs < %s | FileCheck %s --check-prefix=X64
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -O0 -verify-machineinstrs < %s | FileCheck %s --check-prefix=A64
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -O2 -verify-machineinstrs < %s | FileCheck %s --check-prefix=A64
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -O2 < %s | grep -c '^__cj_heap_range_scan_slow:' | FileCheck %s --check-prefix=ONE
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -O2 < %s | grep -c '^__cj_heap_range_scan_slow:' | FileCheck %s --check-prefix=ONE
;
; The slot-domain test keeps the entry-0 range check inline (2000:1 toward the
; hit). A miss calls one module-local cold helper that keeps the count <= 100
; trap and scans entries 1..count-1. Every unproven site shares that helper:
; no site carries its own trap or loop. The helper has no GC strategy and the
; call is a gc-leaf-function call, so it is neither a statepoint nor an epoch
; boundary; its i1 result branches straight to the heap or accessor block.
;
; IR-LABEL: define void @site_write(
; IR: %cj.store.inheap.first.start = load i64, i64* getelementptr inbounds ([100 x i64], [100 x i64]* @g_cjHeapRangeStart, i64 0, i64 0)
; IR: %cj.store.inheap.first.end = load i64, i64* getelementptr inbounds ([100 x i64], [100 x i64]* @g_cjHeapRangeEnd, i64 0, i64 0)
; IR: br i1 %cj.store.inheap.first.hit, label %storeFast, label %cj.store.inheap.scan, !prof ![[W:[0-9]+]]
; IR-NOT: @llvm.trap
; IR-NOT: @g_cjHeapRangeCount
; IR-NOT: statepoint
; IR: cj.store.inheap.scan:
; IR-NEXT: %cj.store.inheap.scan.hit = call x86_regcallcc i1 @__cj_heap_range_scan_slow(i64 %{{.*}}) #[[CALLATTR:[0-9]+]]
; IR-NEXT: br i1 %cj.store.inheap.scan.hit, label %storeFast, label %storeAccessor
; IR-NOT: cj.store.inheap.result
; IR-NOT: cj.store.inheap.done
; IR-NOT: cj.store.inheap.loop
; IR-NOT: @llvm.trap
; IR-NOT: statepoint
; IR: storeAccessor:
; IR: call void @CJ_MCC_WriteRefField_Strong
; IR-LABEL: define i8 addrspace(1)* @site_read(
; IR: define internal x86_regcallcc i1 @__cj_heap_range_scan_slow(i64 %place) unnamed_addr #[[FNATTR:[0-9]+]] {
; IR: %n = load i64, i64* @g_cjHeapRangeCount
; IR: %count.valid = icmp ule i64 %n, 100
; IR: br i1 %count.valid, label %check, label %invalid
; IR: invalid:
; IR-NEXT: call void @llvm.trap()
; IR-NEXT: unreachable
; IR: check:
; IR: icmp ugt i64 %n, 1
; IR: label %loop, label %miss
; IR: loop:
; IR-NEXT: %index = phi i64 [ 1, %check ], [ %next.index, %next ]
; IR: getelementptr inbounds [100 x i64], [100 x i64]* @g_cjHeapRangeStart, i64 0, i64 %index
; IR: getelementptr inbounds [100 x i64], [100 x i64]* @g_cjHeapRangeEnd, i64 0, i64 %index
; IR: icmp uge i64 %place, %start
; IR: icmp ult i64 %place, %end
; IR: br i1 %in.range, label %hit, label %next
; IR: next:
; IR-NEXT: %next.index = add i64 %index, 1
; IR-NEXT: [[LIVE:%.*]] = icmp ult i64 %next.index, %n
; IR-NEXT: br i1 [[LIVE]], label %loop, label %miss
; IR: hit:
; IR-NEXT: ret i1 true
; IR: miss:
; IR-NEXT: ret i1 false
; IR-NOT: define {{.*}}@__cj_heap_range_scan_slow
; IR-DAG: attributes #[[FNATTR]] = { cold noinline nounwind optsize "gc-leaf-function" "no_caller_saved_registers" }
; IR-DAG: attributes #[[CALLATTR]] = { cold nounwind "gc-leaf-function" "no_caller_saved_registers" }
; IR-DAG: ![[W]] = !{!"branch_weights", i32 2000, i32 1}
;
; X64-LABEL: site_write:
; X64-NOT: ud2
; X64: callq __cj_heap_range_scan_slow
; X64-NOT: ud2
; X64-LABEL: site_read:
; X64-NOT: ud2
; X64: callq __cj_heap_range_scan_slow
; X64-NOT: ud2
; X64-NOT: .globl __cj_heap_range_scan_slow
; X64-LABEL: __cj_heap_range_scan_slow:
; X64: ud2
;
; A64-LABEL: site_write:
; A64-NOT: brk
; A64: bl __cj_heap_range_scan_slow
; A64-NOT: brk
; A64-LABEL: site_read:
; A64-NOT: brk
; A64: bl __cj_heap_range_scan_slow
; A64-NOT: brk
; A64-NOT: .globl __cj_heap_range_scan_slow
; A64-LABEL: __cj_heap_range_scan_slow:
; A64: brk #0x1
;
; ONE: {{^1$}}

define void @site_write(i8 addrspace(1)* %value, i8 addrspace(1)* %base,
                        i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %value, i8 addrspace(1)* %base,
                                i8 addrspace(1)* addrspace(1)* %slot, i32 1)
  ret void
}

define i8 addrspace(1)* @site_read(i8 addrspace(1)* %base,
                                   i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  %value = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base,
                       i8 addrspace(1)* addrspace(1)* %slot)
  ret i8 addrspace(1)* %value
}

declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
