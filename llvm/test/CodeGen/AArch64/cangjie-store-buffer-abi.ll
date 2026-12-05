; RUN: llc -mtriple=aarch64-unknown-linux-gnu -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s --check-prefixes=FIXED,LINUX --implicit-check-not=g_cjStoreBarrier
; RUN: llc -mtriple=arm64-apple-darwin -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s --check-prefixes=FIXED,DARWIN --implicit-check-not=g_cjStoreBarrier
; RUN: llc -mtriple=aarch64-unknown-linux-musl -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s --check-prefix=DYNAMIC

declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)

define void @store_ref(i8 addrspace(1)* %value, i8 addrspace(1)* %base,
                       i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
; FIXED-LABEL: define void @store_ref(
; FIXED: %cj.store.buffer = load i8*
; LINUX-NEXT: getelementptr i8, i8* %cj.store.buffer, i64 832
; DARWIN-NEXT: getelementptr i8, i8* %cj.store.buffer, i64 848
; FIXED: %cj.store.next = sub i64 %cj.store.current, 16
; FIXED: getelementptr i8, i8* %cj.store.buffer, i64 0
; FIXED: getelementptr i8, i8* %cj.store.entry, i64 0
; FIXED: getelementptr i8, i8* %cj.store.entry, i64 8
; DYNAMIC-LABEL: define void @store_ref(
; DYNAMIC: load i64, i64* @g_cjStoreBarrierBufferCurrentOffset
; DYNAMIC: load i64, i64* @g_cjStoreBarrierEntrySize
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %value, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 1)
  ret void
}
