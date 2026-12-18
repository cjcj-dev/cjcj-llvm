; RUN: opt '-passes=cj-devirtual-opt' --cangjie-pipeline -S < %s | FileCheck %s
;
; Interface calls are only devirtualized through a well-formed extension def.
; A def whose scalar fields are not constant integers can not be decoded, and a
; where condition that is not a plain function (here an alias) still makes the
; def conditional. Both calls must stay virtual and must not crash the pass.

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, %ExtensionDef**, i8*, i8* }
%ExtensionDef = type { i32, i8, i8, i16, i8*, i8*, i8*, i8* }

@"std.core:Object.ti" = external global %TypeInfo
@opaque = external global i8

@"default:A.ti" = internal global %TypeInfo { i8* null, i8 -128, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* @"std.core:Object.ti", %ExtensionDef** null, i8* null, i8* null } #0
@"default:M.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:N.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0

; The function table size is not a constant integer.
@"default:A_ed_default:M.ft" = internal global [1 x i8*] [i8* bitcast (i64 (i8 addrspace(1)*, %TypeInfo*)* @impl_M to i8*)]
@"default:A_ed_default:M" = internal global %ExtensionDef { i32 0, i8 1, i8 0, i16 ptrtoint (i8* @opaque to i16), i8* bitcast (%TypeInfo* @"default:A.ti" to i8*), i8* bitcast (%TypeInfo* @"default:M.ti" to i8*), i8* null, i8* bitcast ([1 x i8*]* @"default:A_ed_default:M.ft" to i8*) }

; The where condition is reached through an alias.
@"default:A_ed_default:N.ft" = internal global [1 x i8*] [i8* bitcast (i64 (i8 addrspace(1)*, %TypeInfo*)* @impl_N to i8*)]
@"default:A_ed_default:N" = internal global %ExtensionDef { i32 0, i8 1, i8 0, i16 1, i8* bitcast (%TypeInfo* @"default:A.ti" to i8*), i8* bitcast (%TypeInfo* @"default:N.ti" to i8*), i8* bitcast (i1 (i32, %TypeInfo**)* @wFn_alias to i8*), i8* bitcast ([1 x i8*]* @"default:A_ed_default:N.ft" to i8*) }
@wFn_alias = internal alias i1 (i32, %TypeInfo**), i1 (i32, %TypeInfo**)* @"default:A_ed_default:N_wFn"

; CHECK-LABEL: define i64 @malformed_func_table_size(
; CHECK-NOT: @impl_
; CHECK: %fp = load i8*, i8** %slot
; CHECK-NEXT: %f = bitcast i8* %fp to
; CHECK-NEXT: %r = call i64 %f(
; CHECK-NOT: @impl_
; CHECK: ret i64 %r
define i64 @malformed_func_table_size() {
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @"default:A.ti" to i8*), i32 8)
  %tip = bitcast i8 addrspace(1)* %obj to %TypeInfo* addrspace(1)*
  %ti = load %TypeInfo*, %TypeInfo* addrspace(1)* %tip, align 8
  %ti8 = bitcast %TypeInfo* %ti to i8*
  %mt = call i8* @CJ_MCC_GetMTable(i8* %ti8, i8* bitcast (%TypeInfo* @"default:M.ti" to i8*))
  %slots = bitcast i8* %mt to i8**
  %slot = getelementptr i8*, i8** %slots, i32 0
  %fp = load i8*, i8** %slot, !FuncTable !0
  %f = bitcast i8* %fp to i64 (i8 addrspace(1)*, %TypeInfo*)*
  %r = call i64 %f(i8 addrspace(1)* %obj, %TypeInfo* %ti)
  ret i64 %r
}

; CHECK-LABEL: define i64 @aliased_where_condition(
; CHECK-NOT: @impl_
; CHECK: %fp = load i8*, i8** %slot
; CHECK-NEXT: %f = bitcast i8* %fp to
; CHECK-NEXT: %r = call i64 %f(
; CHECK-NOT: @impl_
; CHECK: ret i64 %r
define i64 @aliased_where_condition() {
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @"default:A.ti" to i8*), i32 8)
  %tip = bitcast i8 addrspace(1)* %obj to %TypeInfo* addrspace(1)*
  %ti = load %TypeInfo*, %TypeInfo* addrspace(1)* %tip, align 8
  %ti8 = bitcast %TypeInfo* %ti to i8*
  %mt = call i8* @CJ_MCC_GetMTable(i8* %ti8, i8* bitcast (%TypeInfo* @"default:N.ti" to i8*))
  %slots = bitcast i8* %mt to i8**
  %slot = getelementptr i8*, i8** %slots, i32 0
  %fp = load i8*, i8** %slot, !FuncTable !0
  %f = bitcast i8* %fp to i64 (i8 addrspace(1)*, %TypeInfo*)*
  %r = call i64 %f(i8 addrspace(1)* %obj, %TypeInfo* %ti)
  ret i64 %r
}

define internal i64 @impl_M(i8 addrspace(1)* %this, %TypeInfo* %outerTI) {
  ret i64 1
}

define internal i64 @impl_N(i8 addrspace(1)* %this, %TypeInfo* %outerTI) {
  ret i64 2
}

define private i1 @"default:A_ed_default:N_wFn"(i32 %n, %TypeInfo** %args) {
  ret i1 false
}

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)
declare i8* @CJ_MCC_GetMTable(i8*, i8*)

attributes #0 = { "CFileKlass" }

!0 = !{i64 0}
