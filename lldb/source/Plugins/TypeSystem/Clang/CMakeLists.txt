set(LLDB_TYPESYSTEM_CLANG_EXTRA_LIBS)
if(LLDB_ENABLE_CANGJIE_EXPR)
  list(APPEND LLDB_TYPESYSTEM_CLANG_EXTRA_LIBS
    lldbPluginExpressionParserCangjie
  )
endif()

add_lldb_library(lldbPluginTypeSystemClang PLUGIN
  TypeSystemClang.cpp

  LINK_COMPONENTS
    Support
  LINK_LIBS
    lldbCore
    lldbSymbol
    lldbTarget
    lldbUtility
    lldbPluginExpressionParserClang
    ${LLDB_TYPESYSTEM_CLANG_EXTRA_LIBS}
    lldbPluginSymbolFileDWARF
    lldbPluginSymbolFilePDB
    lldbPluginObjCRuntime
  CLANG_LIBS
    clangAST
    clangBasic
    clangFrontend
    clangSema
)
