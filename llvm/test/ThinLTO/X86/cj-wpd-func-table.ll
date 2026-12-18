; End-to-end Tier-3 ThinLTO WPD for a Cangjie class virtual call
; (docs/design/thinlto_wpd_devirtualization.md 3.3, 3.4). caller.ll holds the
; call site, lowered with -cj-wpd-type-tests; impl.ll holds the `.ft` table
; with `!type` (Phase 1). Under whole-program visibility the single-impl slot
; becomes a direct call in the ThinLTO backend; without it the public type
; test is dropped and the call stays indirect (fail closed).
; REQUIRES: x86-registered-target
; RUN: rm -rf %t && split-file %s %t
; RUN: opt -passes=cj-runtime-lowering -cj-wpd-type-tests -module-summary %t/caller.ll -o %t/caller.bc
; RUN: opt -module-summary %t/impl.ll -o %t/impl.bc
; RUN: llvm-dis -opaque-pointers %t/caller.bc -o - | FileCheck %s --check-prefix=SUMMARY
; RUN: llvm-dis -opaque-pointers %t/impl.bc -o - | FileCheck %s --check-prefix=VTSUMMARY

; RUN: llvm-lto2 run -opaque-pointers -cangjie-pipeline %t/caller.bc %t/impl.bc -save-temps -o %t/wpv \
; RUN:   -whole-program-visibility -pass-remarks=wholeprogramdevirt \
; RUN:   -r=%t/caller.bc,caller,px -r=%t/caller.bc,A.ti, -r=%t/caller.bc,CJ_MCC_UpdateVMT, \
; RUN:   -r=%t/caller.bc,CJ_MCC_C2NStub, -r=%t/caller.bc,CJ_MCC_C2NStubNoFP, \
; RUN:   -r=%t/caller.bc,CJ_MCC_N2CStub, -r=%t/caller.bc,CJ_MCC_OnFinalizerCreated, \
; RUN:   -r=%t/impl.bc,B.ed,px -r=%t/impl.bc,B.foo,px -r=%t/impl.bc,B.bar,px -r=%t/impl.bc,B.ti, \
; RUN:   2>&1 | FileCheck %s --check-prefix=REMARK
; RUN: llvm-dis -opaque-pointers %t/wpv.1.4.opt.bc -o - | FileCheck %s --check-prefix=WPV

; RUN: llvm-lto2 run -opaque-pointers -cangjie-pipeline %t/caller.bc %t/impl.bc -save-temps -o %t/pub \
; RUN:   -pass-remarks=wholeprogramdevirt \
; RUN:   -r=%t/caller.bc,caller,px -r=%t/caller.bc,A.ti, -r=%t/caller.bc,CJ_MCC_UpdateVMT, \
; RUN:   -r=%t/caller.bc,CJ_MCC_C2NStub, -r=%t/caller.bc,CJ_MCC_C2NStubNoFP, \
; RUN:   -r=%t/caller.bc,CJ_MCC_N2CStub, -r=%t/caller.bc,CJ_MCC_OnFinalizerCreated, \
; RUN:   -r=%t/impl.bc,B.ed,px -r=%t/impl.bc,B.foo,px -r=%t/impl.bc,B.bar,px -r=%t/impl.bc,B.ti, \
; RUN:   2>&1 | FileCheck %s --check-prefix=NOREMARK --allow-empty
; RUN: llvm-dis -opaque-pointers %t/pub.1.4.opt.bc -o - | FileCheck %s --check-prefix=PUB

; other.ll adds a second implementation of slot 1 in a module that also holds
; a type-tested call site. Under whole-program visibility neither call is
; devirtualized, both stay indirect and no type test or assume survives.
; RUN: opt -passes=cj-runtime-lowering -cj-wpd-type-tests -module-summary %t/other.ll -o %t/other.bc
; RUN: llvm-lto2 run -opaque-pointers -cangjie-pipeline %t/caller.bc %t/impl.bc %t/other.bc -save-temps -o %t/two \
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
; RUN: llvm-dis -opaque-pointers %t/two.1.5.precodegen.bc -o - | FileCheck %s --check-prefix=TWO
; RUN: llvm-dis -opaque-pointers %t/two.3.5.precodegen.bc -o - | FileCheck %s --check-prefix=TWO2

; The caller's summary records the type-tested call of slot 1 (offset 8), and
; the `.ft` table is a compatible vtable of the same type id.
; SUMMARY: ^{{[0-9]+}} = gv: (name: "caller", {{.*}}typeIdInfo: (typeTestAssume{{(Const)?}}VCalls: ((vFuncId: (guid: [[GUID:[0-9]+]], offset: 8)
; VTSUMMARY: gv: (name: "B_ed_default:A.ft", {{.*}}vTableFuncs: ((virtFunc: ^{{[0-9]+}}, offset: 0), (virtFunc: ^{{[0-9]+}}, offset: 8))
; VTSUMMARY: typeidCompatibleVTable: (name: "_CJT.vt.default:A", summary: ((offset: 0, ^{{[0-9]+}})))

; REMARK: single-impl: devirtualized a call to B.bar
; NOREMARK-NOT: devirtualized

; WPV-LABEL: define {{.*}}i64 @caller(
; WPV: call void @CJ_MCC_UpdateVMT(
; WPV-NOT: type.test
; WPV: call i64 @B.bar(ptr addrspace(1) %obj)

; PUB-LABEL: define {{.*}}i64 @caller(
; PUB-NOT: type.test
; PUB-NOT: @B.bar
; PUB: call i64 %{{.*}}(ptr addrspace(1) %obj)

; TWO-NOT: type.test
; TWO-NOT: llvm.assume
; TWO-LABEL: define {{.*}}i64 @caller(
; TWO-NOT: @B.bar
; TWO: call i64 %{{.*}}(ptr addrspace(1) %obj)

; TWO2-NOT: type.test
; TWO2-NOT: llvm.assume
; TWO2-LABEL: define {{.*}}i64 @caller2(
; TWO2-NOT: @C.bar
; TWO2: call i64 %{{.*}}(ptr addrspace(1) %obj)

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

; `.ft` of class B for the slots introduced by class A (private, as emitted by
; codegen), reachable from B's ExtensionDef stand-in @B.ed.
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
