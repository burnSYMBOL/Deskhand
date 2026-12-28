#!/bin/bash
# Pictures of every page, four to a sheet: ./shots.sh <folder>
cd "$(dirname "$0")"; S=$1; rm -rf "$S"; .build/debug/Deskhand --shots "$S"; cd "$S"
cat > /tmp/dh-sheet.swift <<'S'
import AppKit
let f=try! FileManager.default.contentsOfDirectory(atPath:".").filter{$0.hasSuffix("png")}.sorted()
for (n,part) in stride(from:0,to:f.count,by:4).map({Array(f[$0..<min($0+4,f.count)])}).enumerated(){
 let i=NSImage(size:NSSize(width:1000,height:720));i.lockFocus();NSColor.gray.set();NSRect(x:0,y:0,width:1000,height:720).fill()
 for (k,x) in part.enumerated(){let m=NSImage(contentsOfFile:x)!,s=min(498/m.size.width,358/m.size.height,1);m.draw(in:NSRect(x:CGFloat(k%2)*500,y:k<2 ? 360:0,width:m.size.width*s,height:m.size.height*s))}
 i.unlockFocus();try! NSBitmapImageRep(data:i.tiffRepresentation!)!.representation(using:.jpeg,properties:[.compressionFactor:0.85])!.write(to:URL(fileURLWithPath:"sheet\(n).jpg"))}
S
swift /tmp/dh-sheet.swift; rm /tmp/dh-sheet.swift; ls
