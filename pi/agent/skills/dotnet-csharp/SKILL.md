---
name: dotnet-csharp
description: Build and run offline zero-dependency .NET (C#) console/library projects with a Makefile. Use when creating or editing .csproj or .cs files.
---

# .NET (C#) + Makefile Guide

## Minimal `App.csproj` (TargetFramework `net11.0`, zero NuGet deps)

```xml
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net11.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
  </PropertyGroup>
</Project>
```

## Minimal `Makefile` (literal TAB on recipe lines)

```makefile
.PHONY: check test

check:
	dotnet build --nologo -v quiet

test:
	dotnet run --nologo
```

## Self-Contained Tests Without NuGet

- Keep domain classes in `src/<Name>.cs` under `namespace App;`.
- Put assertions in `tests/<Name>Tests.cs` (`public static void Run()`) throwing `new Exception(...)` on failure.
- Call `App.<Name>Tests.Run(); Console.WriteLine("OK");` from `Program.cs`.
- Verify with `LC_ALL=C make test`.
