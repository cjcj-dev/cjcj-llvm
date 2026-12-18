; Tier-3 WPD (docs/design/thinlto_wpd_devirtualization.md 3.3): with
; -cj-wpd-type-tests, lowering llvm.cj.get.vtable.func asserts that the loaded
; function table pointer is a `_CJT.vt.<IntroType>` table, right after
; CJ_MCC_UpdateVMT has published it. Without the flag nothing changes.
; REQUIRES: x86-registered-target
; RUN: opt -passes=cj-runtime-lowering,verify -S < %s \
; RUN:   | FileCheck %s --check-prefix=OFF --implicit-check-not=type.test --implicit-check-not=llvm.assume
; RUN: opt -passes=cj-runtime-lowering,verify -cj-wpd-type-tests -S < %s \
; RUN:   | FileCheck %s --check-prefix=ON
; RUN: opt --cangjie-pipeline -cangjie-lto -cj-wpd-type-tests -mtriple=x86_64-unknown-linux-gnu \
; RUN:   -passes='default<O2>' -verify-each -S < %s | FileCheck %s --check-prefix=PRELINK

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@A.ti = external global %TypeInfo #0

declare ptr @llvm.cj.get.vtable.func(ptr, i64, i64, ptr)

; OFF-LABEL: define i64 @vcall(
; OFF: call void @CJ_MCC_UpdateVMT(
; OFF: call i64 %{{.*}}(ptr addrspace(1) %obj)

; ON-LABEL: define i64 @vcall(
; ON: call void @CJ_MCC_UpdateVMT(ptr %ti, ptr @A.ti, ptr [[EXT:%.*]])
; ON-NEXT: [[FTP:%.*]] = getelementptr {{.*}}, ptr [[EXT]], i64 0, i32 7
; ON-NEXT: [[FT:%.*]] = load ptr, ptr [[FTP]], align 8, !invariant.load
; ON-NEXT: [[T:%.*]] = call i1 @llvm.public.type.test(ptr [[FT]], metadata !"_CJT.vt.default:A")
; ON-NEXT: call void @llvm.assume(i1 [[T]])
; ON-NEXT: [[SLOT:%.*]] = getelementptr ptr, ptr [[FT]], i64 2
; ON-NEXT: [[FP:%.*]] = load ptr, ptr [[SLOT]], align 8, !invariant.load !{{[0-9]+}}, !IntroType
; ON-NEXT: [[W:%.*]] = call ptr @llvm.cj.vfe.info(ptr [[FP]], metadata !{{[0-9]+}}, i64 2)
; ON-NEXT: call i64 [[W]](ptr addrspace(1) %obj)

; PRELINK-LABEL: define i64 @vcall(
; PRELINK: call void @CJ_MCC_UpdateVMT(
; PRELINK: [[T:%.*]] = call i1 @llvm.public.type.test(ptr [[FT:%.*]], metadata !"_CJT.vt.default:A")
; PRELINK-NEXT: call void @llvm.assume(i1 [[T]])
; PRELINK-NEXT: getelementptr ptr, ptr [[FT]], i64 2
; PRELINK: call i64 %{{.*}}(ptr addrspace(1) %obj)
define i64 @vcall(ptr addrspace(1) %obj, ptr %ti) gc "cangjie" {
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 1, i64 2, ptr @A.ti), !IntroType !0, !objType !1
  %r = call i64 %fn(ptr addrspace(1) %obj)
  ret i64 %r
}

; A lookup without !IntroType has no type id to assert: no test is emitted.
; ON-LABEL: define i64 @no_intro(
; ON-NOT: type.test
; ON-NOT: llvm.assume
; ON: ret i64
define i64 @no_intro(ptr addrspace(1) %obj, ptr %ti) gc "cangjie" {
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 1, i64 2, ptr @A.ti), !objType !1
  %r = call i64 %fn(ptr addrspace(1) %obj)
  ret i64 %r
}

; ON: declare i1 @llvm.public.type.test(ptr, metadata)

attributes #0 = { "CFileKlass" }

!0 = !{!"default:A"}
!1 = !{!"default:A.ti"}
