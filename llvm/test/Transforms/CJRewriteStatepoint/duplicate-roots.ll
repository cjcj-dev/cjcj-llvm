; RUN: opt -S -passes='cj-rewrite-statepoint<O2>' %s | FileCheck %s

; The caller uses the same object as the field owner and as the address
; base. Merge the identical phis before they acquire separate relocations.
; CHECK-LABEL: define ptr addrspace(1) @duplicate(
; CHECK: [[ROOT:%.*]] = phi ptr addrspace(1)
; CHECK-NOT: phi ptr addrspace(1)
; CHECK: "gc-live"(ptr addrspace(1) [[ROOT]])
; CHECK: [[R:%.*]] = call {{.*}}@llvm.cj.gc.relocate
; CHECK-NOT: @llvm.cj.gc.relocate
; CHECK: getelementptr ptr, ptr addrspace(1) [[R]], i64 1
; CHECK: @llvm.cj.gcread.ref(ptr addrspace(1) [[R]],
define ptr addrspace(1) @duplicate(ptr addrspace(1) %a, ptr addrspace(1) %b, i1 %c) gc "cangjie" {
entry:
  br i1 %c, label %left, label %join
left:
  br label %join
join:
  %owner = phi ptr addrspace(1) [ %a, %entry ], [ %b, %left ]
  %base = phi ptr addrspace(1) [ %a, %entry ], [ %b, %left ]
  call void @poll()
  %slot = getelementptr ptr, ptr addrspace(1) %base, i64 1
  %value = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %value
}

; CHECK-LABEL: define ptr addrspace(1) @distinct(
; CHECK: "gc-live"(ptr addrspace(1) %{{.*}}, ptr addrspace(1) %{{.*}})
define ptr addrspace(1) @distinct(ptr addrspace(1) %a, ptr addrspace(1) %b, i1 %c) gc "cangjie" {
entry:
  br i1 %c, label %left, label %join
left:
  br label %join
join:
  %owner = phi ptr addrspace(1) [ %a, %entry ], [ %b, %left ]
  %base = phi ptr addrspace(1) [ %b, %entry ], [ %a, %left ]
  call void @poll()
  %slot = getelementptr ptr, ptr addrspace(1) %base, i64 1
  %value = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %value
}

; Vector-of-AS1-pointer GEPs must not enter scalar dereferenceable checks.
; CHECK-LABEL: define <2 x ptr addrspace(1)> @vector_gep(
; CHECK: @llvm.cj.gc.statepoint{{.*}}@poll{{.*}}"gc-live"(<2 x ptr addrspace(1)> %a)
; CHECK: [[V:%.*]] = call {{.*}}@llvm.cj.gc.relocate
; CHECK: getelementptr ptr, <2 x ptr addrspace(1)> [[V]], i64 1
define <2 x ptr addrspace(1)> @vector_gep(<2 x ptr addrspace(1)> %a) gc "cangjie" {
entry:
  call void @poll()
  %g = getelementptr ptr, <2 x ptr addrspace(1)> %a, i64 1
  ret <2 x ptr addrspace(1)> %g
}

declare void @poll()
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
