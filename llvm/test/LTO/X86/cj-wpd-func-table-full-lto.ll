; End-to-end Tier-3 regular (full) LTO WPD for a Cangjie class virtual call
; (docs/design/thinlto_wpd_devirtualization.md 3.3). The modules are the ones
; of ThinLTO/X86/cj-wpd-func-table.ll, linked with -cangjie-full-lto.
; Under whole-program visibility the single-implementation slot becomes a
; direct call. Once a second module adds another implementation returning a
; different constant, the call must stay indirect: the `.ft` pointer may be a
; runtime-allocated copy published by CJ_MCC_UpdateVMT, so virtual constant
; propagation (loads next to the table) and branch funnels (dispatch on the
; table address) are not allowed, and the `.ft` globals keep their layout.
; REQUIRES: x86-registered-target
; RUN: rm -rf %t && split-file %s %t
; RUN: opt -passes=cj-runtime-lowering -cj-wpd-type-tests %t/caller.ll -o %t/caller.bc
; RUN: llvm-as -opaque-pointers %t/impl.ll -o %t/impl.bc
; RUN: opt -passes=cj-runtime-lowering -cj-wpd-type-tests %t/other.ll -o %t/other.bc

; RUN: llvm-lto2 run -opaque-pointers -cangjie-pipeline -cangjie-full-lto %t/caller.bc %t/impl.bc -save-temps -o %t/one \
; RUN:   -whole-program-visibility -pass-remarks=wholeprogramdevirt \
; RUN:   -r=%t/caller.bc,caller,px -r=%t/caller.bc,A.ti, -r=%t/caller.bc,CJ_MCC_UpdateVMT, \
; RUN:   -r=%t/caller.bc,CJ_MCC_C2NStub, -r=%t/caller.bc,CJ_MCC_C2NStubNoFP, \
; RUN:   -r=%t/caller.bc,CJ_MCC_N2CStub, -r=%t/caller.bc,CJ_MCC_OnFinalizerCreated, \
; RUN:   -r=%t/impl.bc,B.ed,px -r=%t/impl.bc,B.foo,px -r=%t/impl.bc,B.bar,px -r=%t/impl.bc,B.ti, \
; RUN:   2>&1 | FileCheck %s --check-prefix=REMARK
; RUN: llvm-dis -opaque-pointers %t/one.0.4.opt.bc -o - | FileCheck %s --check-prefix=ONE \
; RUN:   --implicit-check-not=type.test --implicit-check-not=llvm.assume

; RUN: llvm-lto2 run -opaque-pointers -cangjie-pipeline -cangjie-full-lto %t/caller.bc %t/impl.bc %t/other.bc -save-temps -o %t/two \
; RUN:   -whole-program-visibility -pass-remarks=wholeprogramdevirt \
; RUN:   -r=%t/caller.bc,caller,px -r=%t/caller.bc,A.ti, -r=%t/caller.bc,CJ_MCC_UpdateVMT, \
; RUN:   -r=%t/caller.bc,CJ_MCC_C2NStub, -r=%t/caller.bc,CJ_MCC_C2NStubNoFP, \
; RUN:   -r=%t/caller.bc,CJ_MCC_N2CStub, -r=%t/caller.bc,CJ_MCC_OnFinalizerCreated, \
; RUN:   -r=%t/impl.bc,B.ed,px -r=%t/impl.bc,B.foo,px -r=%t/impl.bc,B.bar,px -r=%t/impl.bc,B.ti, \
; RUN:   -r=%t/other.bc,caller2,px -r=%t/other.bc,C.ed,px -r=%t/other.bc,C.foo,px -r=%t/other.bc,C.bar,px \
; RUN:   -r=%t/other.bc,A.ti, -r=%t/other.bc,C.ti, -r=%t/other.bc,CJ_MCC_UpdateVMT, \
; RUN:   -r=%t/other.bc,CJ_MCC_C2NStub, -r=%t/other.bc,CJ_MCC_C2NStubNoFP, \
; RUN:   -r=%t/other.bc,CJ_MCC_N2CStub, -r=%t/other.bc,CJ_MCC_OnFinalizerCreated, \
; RUN:   2>&1 | FileCheck %s --check-prefix=NOREMARK --allow-empty
; RUN: llvm-dis -opaque-pointers %t/two.0.4.opt.bc -o - | FileCheck %s --check-prefix=TWO \
; RUN:   --implicit-check-not=__typeid_ --implicit-check-not=branch_funnel \
; RUN:   --implicit-check-not=type.test --implicit-check-not=llvm.assume

; REMARK: single-impl: devirtualized a call to B.bar
; NOREMARK-NOT: devirtualized

; ONE-LABEL: define {{.*}}i64 @caller(
; ONE: call void @CJ_MCC_UpdateVMT(
; ONE: call i64 @B.bar(ptr addrspace(1) %obj)

; Both `.ft` tables keep their layout (no constants packed around them) and no
; type test or assume is left behind.
; TWO: @"B_ed_default:A.ft" = private {{(unnamed_addr )?}}constant [4 x ptr] [ptr @B.foo, ptr @B.bar, ptr @B.ti, ptr @B.ti]
; TWO: @"C_ed_default:A.ft" = private {{(unnamed_addr )?}}constant [4 x ptr] [ptr @C.foo, ptr @C.bar, ptr @C.ti, ptr @C.ti]
; TWO-LABEL: define {{.*}}i64 @caller(
; TWO: call void @CJ_MCC_UpdateVMT(
; TWO-NOT: @{{[BC]}}.bar
; TWO: [[R:%.*]] = {{(tail )?}}call i64 %{{.*}}(ptr addrspace(1) %obj)
; TWO-NEXT: ret i64 [[R]]
; caller2 is identical to caller and may be merged into a call to it.
; TWO-LABEL: define {{.*}}i64 @caller2(
; TWO-NOT: @{{[BC]}}.bar
; TWO: ret i64

;--- caller.ll
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@A.ti = external global %TypeInfo

declare ptr @llvm.cj.get.vtable.func(ptr, i64, i64, ptr)

define i64 @caller(ptr addrspace(1) %obj, ptr %ti) {
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 0, i64 1, ptr @A.ti), !IntroType !0, !objType !1
  %r = call i64 %fn(ptr addrspace(1) %obj)
  ret i64 %r
}

!0 = !{!"default:A"}
!1 = !{!"default:A.ti"}
!llvm.module.flags = !{!2}
!2 = !{i32 1, !"CJBC", i32 1}

;--- impl.ll
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@B.ti = external global %TypeInfo

@"B_ed_default:A.ft" = private constant [4 x ptr] [ptr @B.foo, ptr @B.bar, ptr @B.ti, ptr @B.ti], !type !0
@B.ed = constant ptr @"B_ed_default:A.ft"

define i64 @B.foo(ptr addrspace(1) %this) noinline { ret i64 1 }
define i64 @B.bar(ptr addrspace(1) %this) noinline { ret i64 2 }

!0 = !{i64 0, !"_CJT.vt.default:A"}
!llvm.module.flags = !{!1}
!1 = !{i32 1, !"CJBC", i32 1}

;--- other.ll
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@A.ti = external global %TypeInfo
@C.ti = external global %TypeInfo

@"C_ed_default:A.ft" = private constant [4 x ptr] [ptr @C.foo, ptr @C.bar, ptr @C.ti, ptr @C.ti], !type !2
@C.ed = constant ptr @"C_ed_default:A.ft"

define i64 @C.foo(ptr addrspace(1) %this) noinline { ret i64 3 }
define i64 @C.bar(ptr addrspace(1) %this) noinline { ret i64 4 }

declare ptr @llvm.cj.get.vtable.func(ptr, i64, i64, ptr)

define i64 @caller2(ptr addrspace(1) %obj, ptr %ti) {
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 0, i64 1, ptr @A.ti), !IntroType !0, !objType !1
  %r = call i64 %fn(ptr addrspace(1) %obj)
  ret i64 %r
}

!0 = !{!"default:A"}
!1 = !{!"default:A.ti"}
!2 = !{i64 0, !"_CJT.vt.default:A"}
!llvm.module.flags = !{!3}
!3 = !{i32 1, !"CJBC", i32 1}
