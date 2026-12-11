; RUN: llc --cangjie-pipeline -mtriple=x86_64 -O0 -verify-machineinstrs -print-module-scope -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s
; RUN: llc --cangjie-pipeline -mtriple=x86_64 -O2 -verify-machineinstrs -print-module-scope -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s
;
; P01 slot-domain ABI extension for P04 ZGC reservations. The runtime owns up
; to ZMaxVirtualReservations=100 disjoint ranges and clears every entry before
; publishing (zAddress.cpp PublishCompilerHeapRanges), so entries at or beyond
; the live count are the empty range [0, 0). Entry 0 is tested inline without
; the count; only a miss calls the module-local cold helper, which loads the
; count, keeps the capacity trap and scans the remaining live entries
; 1..count-1. Each decision branches directly to the heap or accessor path; no
; boolean result is rematerialized.
;
; CHECK-DAG: @g_cjHeapRangeCount = external global i64
; CHECK-DAG: @g_cjHeapRangeStart = external global [100 x i64]
; CHECK-DAG: @g_cjHeapRangeEnd = external global [100 x i64]
;
; CHECK-LABEL: define void @p04_write(
; CHECK: %cj.store.inheap.first.start = load i64, i64* getelementptr inbounds ([100 x i64], [100 x i64]* @g_cjHeapRangeStart, i64 0, i64 0)
; CHECK: %cj.store.inheap.first.end = load i64, i64* getelementptr inbounds ([100 x i64], [100 x i64]* @g_cjHeapRangeEnd, i64 0, i64 0)
; CHECK-DAG: [[OFFSET:%.*]] = sub i64 {{%.*}}, %cj.store.inheap.first.start
; CHECK-DAG: [[SIZE:%.*]] = sub i64 %cj.store.inheap.first.end, %cj.store.inheap.first.start
; CHECK: %cj.store.inheap.first.hit = icmp ult i64 [[OFFSET]], [[SIZE]]
; CHECK: br i1 %cj.store.inheap.first.hit, label %storeFast, label %cj.store.inheap.scan, !prof
; CHECK: cj.store.inheap.scan:
; CHECK-NEXT: %cj.store.inheap.scan.hit = call i1 @__cj_heap_range_scan_slow(i64 %{{.*}})
; CHECK-NEXT: br i1 %cj.store.inheap.scan.hit, label %storeFast, label %storeAccessor
; CHECK-NOT: cj.store.inheap.result
; CHECK-NOT: cj.store.inheap.done
; CHECK-NOT: @llvm.trap
; CHECK: storeAccessor:
; CHECK: call void @CJ_MCC_WriteRefField_Strong
; CHECK: storeFast:
; CHECK-NOT: call void @CJ_MCC_PostWriteRefField
;
; CHECK-LABEL: define i8 addrspace(1)* @p04_read(
; CHECK: %cj.read.inheap.first.start = load i64, i64* getelementptr inbounds ([100 x i64], [100 x i64]* @g_cjHeapRangeStart, i64 0, i64 0)
; CHECK: %cj.read.inheap.first.end = load i64, i64* getelementptr inbounds ([100 x i64], [100 x i64]* @g_cjHeapRangeEnd, i64 0, i64 0)
; CHECK-DAG: [[OFFSET:%.*]] = sub i64 {{%.*}}, %cj.read.inheap.first.start
; CHECK-DAG: [[SIZE:%.*]] = sub i64 %cj.read.inheap.first.end, %cj.read.inheap.first.start
; CHECK: %cj.read.inheap.first.hit = icmp ult i64 [[OFFSET]], [[SIZE]]
; CHECK: br i1 %cj.read.inheap.first.hit, label %loadFast, label %cj.read.inheap.scan, !prof
; CHECK: cj.read.inheap.scan:
; CHECK-NEXT: %cj.read.inheap.scan.hit = call i1 @__cj_heap_range_scan_slow(i64 %{{.*}})
; CHECK-NEXT: br i1 %cj.read.inheap.scan.hit, label %loadFast, label %{{.*}}
; CHECK-NOT: cj.read.inheap.result
; CHECK-NOT: cj.read.inheap.done
; CHECK: loadFast:
; CHECK: and i64 {{.*}}, %cj.loadbadmask
; CHECK: br i1 {{.*}}, label %gcNoMarked, label %gcMarked
;
; The shared helper keeps the count <= 100 trap and the 1..count-1 scan.
; CHECK: define internal i1 @__cj_heap_range_scan_slow(i64 %place)
; CHECK: %n = load i64, i64* @g_cjHeapRangeCount
; CHECK: %count.valid = icmp ule i64 %n, 100
; CHECK: br i1 %count.valid, label %check, label %invalid
; CHECK: invalid:
; CHECK-NEXT: call void @llvm.trap()
; CHECK-NEXT: unreachable
; CHECK: check:
; CHECK: [[MORE:%.*]] = icmp ugt i64 %n, 1
; CHECK: br i1 [[MORE]], label %loop, label %miss
; CHECK: loop:
; CHECK: %index = phi i64 [ 1, %check ], [ %next.index, %next ]
; CHECK: getelementptr inbounds [100 x i64], [100 x i64]* @g_cjHeapRangeStart, i64 0, i64 %index
; CHECK: getelementptr inbounds [100 x i64], [100 x i64]* @g_cjHeapRangeEnd, i64 0, i64 %index
; CHECK: icmp uge i64 %place, %start
; CHECK: icmp ult i64 %place, %end
; CHECK: br i1 %in.range, label %hit, label %next
; CHECK: next:
; CHECK: [[LIVE:%.*]] = icmp ult i64 %next.index, %n
; CHECK: br i1 [[LIVE]], label %loop, label %miss
; CHECK: hit:
; CHECK-NEXT: ret i1 true
; CHECK: miss:
; CHECK-NEXT: ret i1 false

define void @p04_write(i8 addrspace(1)* %value, i8 addrspace(1)* %base,
                      i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %value, i8 addrspace(1)* %base,
                                i8 addrspace(1)* addrspace(1)* %slot, i32 1)
  ret void
}


define i8 addrspace(1)* @p04_read(i8 addrspace(1)* %base,
                                 i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  %value = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base,
                       i8 addrspace(1)* addrspace(1)* %slot)
  ret i8 addrspace(1)* %value
}

declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
