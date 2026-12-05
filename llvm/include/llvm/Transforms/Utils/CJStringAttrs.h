//===- CJStringAttrs.h - cangjie cjstring attribute/name markers -*- C++ -*-===//
//
// Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
// This source file is part of the Cangjie project, licensed under Apache-2.0
// with Runtime Library Exception.
//
// See https://cangjie-lang.cn/pages/LICENSE for license information.
//
//===----------------------------------------------------------------------===//
//
// Attribute used by CodeGen to identify Cangjie String literal records.
//
//===----------------------------------------------------------------------===//

#ifndef LLVM_TRANSFORMS_UTILS_CJSTRINGATTRS_H
#define LLVM_TRANSFORMS_UTILS_CJSTRINGATTRS_H

namespace llvm {

inline constexpr const char *CJSTRING_LITERAL_ATTR = "cjstring_literal";

} // namespace llvm

#endif // LLVM_TRANSFORMS_UTILS_CJSTRINGATTRS_H
