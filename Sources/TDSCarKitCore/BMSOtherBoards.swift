// Read-only Swift adaptation of maibms YadiProtocol, MingtangProtocol and LanBaoProtocol (MIT).
import Foundation

extension BMSReadOnlyProtocol {
    // Unofficial CarWithin adaptation of NinebotDash DalyBMSDriver.swift and
    // TianPowerBMSDriver.swift. Modified 2026-12-05. Copyright (c) 2026 Fancy (zyfzsi).
    // SPDX-License-Identifier: GPL-3.0-only; see LICENSES/NinebotDash/LICENSE and NOTICE.
    static let dalyD2Request = Data(withCRC([0xd2,0x03,0,0,0,62]))
    static let daly81Request = Data(withCRC([0x81,0x03,0,0,0,64]))
    static let dalyA5Request: Data = {
        let frame: [UInt8] = [0xa5,0x80,0x90,0x08,0,0,0,0,0,0,0,0]
        return Data(frame + [frame.reduce(0, &+ )])
    }()
    static let tianPowerStatusRequest = Data([0x55,0x04,0x83,0xaa])
    static let tianPowerCapacityRequest = Data([0x55,0x04,0x84,0xaa])

    func drainDaly(_ now: Double) -> [ANTBMSReading] {
        guard pending != nil else { buffer.removeAll(keepingCapacity: true); return [] }
        var readings: [ANTBMSReading] = []
        while !buffer.isEmpty {
            if buffer.count >= 2, (buffer[0] == 0xd2 || buffer[0] == 0x51), buffer[1] == 3 {
                guard buffer.count >= 3 else { break }
                let byteCount = Int(buffer[2]), length = byteCount + 5
                guard (4...220).contains(byteCount) else { buffer.removeFirst(); continue }
                guard buffer.count >= length else { break }
                let frame = Array(buffer.prefix(length))
                let actual = Int(frame[length-2]) | Int(frame[length-1]) << 8
                guard Self.crc(Array(frame.dropLast(2))) == UInt16(actual) else { buffer.removeFirst(); continue }
                buffer.removeFirst(length)
                if frame[0] == 0xd2 && byteCount >= 116 {
                    let decoded=parseDalyModbus(frame, base: 3, now: now, variant: "0xD2")
                    if !decoded.isEmpty { dalyProbeIndex = 0; dalyProtocolLocked = true; readings.append(contentsOf: decoded) }
                } else if frame[0] == 0x51 && byteCount >= 124 {
                    let decoded=parseDaly81(frame, now: now)
                    if !decoded.isEmpty { dalyProbeIndex = 1; dalyProtocolLocked = true; readings.append(contentsOf: decoded) }
                }
                continue
            }
            if buffer.count >= 2, buffer[0] == 0xa5, buffer[1] == 1 {
                guard buffer.count >= 4 else { break }
                guard buffer[3] == 8 else { buffer.removeFirst(); continue }
                guard buffer.count >= 13 else { break }
                let frame = Array(buffer.prefix(13))
                guard frame[12] == frame.prefix(12).reduce(0, &+) else { buffer.removeFirst(); continue }
                buffer.removeFirst(13)
                if frame[2] == 0x90 {
                    var v = BMSValues()
                    v.voltage = Double(BMSBytes(frame).be16(4))/10
                    v.current = (Double(BMSBytes(frame).be16(8))-30000)/10
                    let soc = BMSBytes(frame).be16(10)
                    if soc <= 1000 { v.soc = min(100, max(0, Int((Double(soc)/10).rounded()))) }
                    v.details["协议"] = "达锂 Daly 经典 A5"
                    if let voltage=v.voltage, voltage > 0, voltage <= 650 { dalyProbeIndex = 2; dalyProtocolLocked = true; values=v; complete(now: now); readings.append(v.reading(.daly)) }
                }
                continue
            }
            if let next = buffer.indices.dropFirst().first(where: { i in
                (buffer[i] == 0xd2 || buffer[i] == 0x51) && i+1 < buffer.count && buffer[i+1] == 3
                    || buffer[i] == 0xa5 && i+1 < buffer.count && buffer[i+1] == 1
            }) { buffer.removeFirst(next) }
            else { let keep=min(3,buffer.count); if buffer.count>keep { buffer.removeFirst(buffer.count-keep) }; break }
        }
        if buffer.count > 512 { buffer.removeFirst(buffer.count-160) }
        return readings
    }

    private func parseDalyModbus(_ frame:[UInt8], base:Int, now:Double, variant:String)->[ANTBMSReading] {
        let d=BMSBytes(frame), is81=frame[0] == 0x51
        let voltageOffset=is81 ? 112 : 80, currentOffset=is81 ? 114 : 82, socOffset=is81 ? 116 : 84
        let countOffset=is81 ? 120 : 98, tempCountOffset=is81 ? 122 : 100
        let voltage=Double(d.be16(base+voltageOffset))/10
        let current=(Double(d.be16(base+currentOffset))-30000)/10, rawSOC=d.be16(base+socOffset)
        let count=min(is81 ? 48 : 32,d.be16(base+countOffset)), tempCount=min(8,d.be16(base+tempCountOffset))
        guard voltage > 0, voltage <= 650, rawSOC <= 1000, base+(is81 ? 124 : 114) <= frame.count-2 else { return [] }
        var v=BMSValues();v.voltage=voltage;v.current=current;v.soc=min(100,max(0,Int((Double(rawSOC)/10).rounded())))
        v.remaining=Double(d.be16(base+96))/10;v.cells=(0..<count).map { i in let x=d.be16(base+i*2);return x>0 && x<=6000 ? Double(x)/1000:nil }
        let tempBase=base+(frame[0] == 0x51 ? 96 : 64)
        if tempBase+tempCount*2 <= frame.count-2 { v.temperatures=(0..<tempCount).map { i in let x=d.be16(tempBase+i*2);let t=Double(x)-40;return x>0 && (-40...130).contains(t) ? t:nil } }
        if !is81 {
            v.details["循环次数"]=String(d.be16(base+102));v.details["均衡"]=d.be16(base+104) == 0 ? "关":"开"
            v.details["充电 MOS"]=d.be16(base+106) == 0 ? "关":"开";v.details["放电 MOS"]=d.be16(base+108) == 0 ? "关":"开"
            if base+124 <= frame.count-2 { let bits=UInt64(d.be32(base+116))<<32 | UInt64(d.be32(base+120));v.protection=bits }
            v.delta=Double(d.be16(base+112))/1000
        }
        v.details["协议"]="达锂 / 百衡 Modbus \(variant)";values=v;complete(now:now)
        return [v.reading(.daly)]
    }
    private func parseDaly81(_ frame:[UInt8],now:Double)->[ANTBMSReading] { parseDalyModbus(frame,base:3,now:now,variant:"0x81") }

    func drainTianPower(_ now: Double) -> [ANTBMSReading] {
        guard pending != nil else { buffer.removeAll(keepingCapacity: true); return [] }
        var readings:[ANTBMSReading]=[]
        while buffer.count >= 20 {
            guard buffer[0] == 0x55 else { if let i=buffer.firstIndex(of:0x55) { buffer.removeFirst(i) } else { buffer.removeAll();break }; continue }
            guard buffer[19] == 0xaa else { buffer.removeFirst();continue }
            let frame=Array(buffer.prefix(20));buffer.removeFirst(20);let d=BMSBytes(frame)
            switch frame[2] {
            case 0x83:
                let soc=d.be16(3),voltage=Double(d.be16(5))/100,ambient=Double(d.bi16(9))/10,mos=Double(d.bi16(11))/10
                guard soc<=100,voltage>0,voltage<=650 else { continue }
                var v=BMSValues();v.soc=soc;v.voltage=voltage;v.current=Double(d.bi16(13))/100
                if (-45...130).contains(ambient) { v.temperatures=[ambient] };if (-45...130).contains(mos) {v.mos=mos}
                v.details["协议"]="天邦达 TianPower";values=v;complete(now:now);step += 1;readings.append(v.reading(.tianpower))
            case 0x84:
                let count=min(16,Int(frame[3]));values.capacity=Double(d.be16(5))/100;values.remaining=Double(d.be16(7))/100
                values.details["循环次数"]=String(d.be16(9));values.details["串数"]=String(count)
                let faults=UInt64(d.be32(11))<<32 | UInt64(d.be32(15));values.protection=faults & 0x7fff_fffc_ffff_ffff
                values.details["协议"]="天邦达 TianPower";complete(now:now);step += 1
                if values.voltage != nil { readings.append(values.reading(.tianpower)) }
            default: break
            }
        }
        if buffer.count > 256 { buffer.removeFirst(buffer.count-19) }
        return readings
    }

    func drainYadi(_ now:Double)->[ANTBMSReading] {
        guard pending != nil else { buffer.removeAll();return [] }
        guard let last=buffer.last, (48...57).contains(last)||(65...70).contains(last)||(97...102).contains(last) else { buffer.removeAll();return [] }
        guard buffer.count>=4 else { return [] }
        guard String(decoding:buffer.prefix(4),as:UTF8.self).uppercased()=="F403" else { buffer.removeFirst();return [] }
        guard buffer.count>=6,let header=Self.hex(String(decoding:buffer.prefix(6),as:UTF8.self)) else { return [] }
        let count=Int(header[2]),length=(count+5)*2
        guard buffer.count>=length else { return [] }
        guard let frame=Self.hex(String(decoding:buffer.prefix(length),as:UTF8.self)) else { buffer.removeFirst();return [] }
        buffer.removeFirst(length)
        guard Self.withCRC(Array(frame.dropLast(2)))==frame else {
            pending=nil;step=0;page=[UInt8](repeating:0,count:124);buffer.removeAll();drainUntil=now+3;error="亚迪 CRC 错误，本页作废";return []
        }
        guard count==[60,59,5][step] else { return [] }
        let offset=[0,60,119][step]
        page.replaceSubrange(offset..<offset+count,with:frame[3..<3+count])
        complete(now:now);step+=1;buffer.removeAll()
        guard step==3 else { return [] }
        step=0
        let d=BMSBytes(page),cells=d.u8(63),voltage=Double(d.le16(20))/100
        guard (1...24).contains(cells),voltage>0,voltage<=200 else { return [] }
        values=BMSValues();values.voltage=voltage
        values.soc=d.le16(48)<=1000 ? Int((Double(d.le16(48))/10).rounded()):nil
        values.cells=(0..<cells).map { i in
            let raw=d.le16(68+i*2);return (1...6000).contains(raw) ? Double(raw)/1000:nil
        }
        values.details=["协议":"YADI-F403（待真机验证）","循环次数":String(d.le16(60))]
        values.details["原始容量寄存器"]=d.b[52..<60].map { String(format:"%02X",$0) }.joined()
        return [values.reading(.yadi)]
    }

    func drainMingtang(_ now:Double)->[ANTBMSReading] {
        guard !buffer.isEmpty else { return [] }
        guard buffer[0]==0xe1 else { buffer.removeFirst();return [] }
        guard buffer.count>=6 else { return [] }
        guard buffer[1]==0x11,buffer[2]==0 else { buffer.removeFirst();return [] }
        let tail=BMSBytes(buffer).be16(4)
        guard tail>=6,tail<4096 else { buffer.removeFirst();return [] }
        guard buffer.count>=tail+1 else { return [] }
        let frame=Array(buffer.prefix(tail+1));buffer.removeFirst(tail+1)
        let d=BMSBytes(frame);var fields:[Int:[UInt8]]=[:];var cursor=6
        while cursor<tail {
            guard cursor+3<=tail else { return [] }
            let tag=d.be16(cursor),count=d.u8(cursor+2);cursor+=3
            guard cursor+count<=tail,fields[tag]==nil else { return [] }
            fields[tag]=Array(frame[cursor..<cursor+count]);cursor+=count
        }
        func valid(_ tag:Int,_ length:Int)->Bool {
            switch tag {
            case 3:return length==1 || length==2
            case 4:return length>=2 && length<=128 && length%2==0
            case 5,6,7,10,27...31:return length==2
            case 13,15,25,36,37:return length==4
            case 17,19,21,24,38:return length==1
            case 26:return length>0
            default:return true
            }
        }
        guard fields.allSatisfy({valid($0.key,$0.value.count)}),let v=fields[10],let soc=fields[38],soc[0]<=100 else { return [] }
        let voltage=Double(BMSBytes(v).be16(0))/100
        guard voltage>0,voltage<=384 else { return [] }
        var reading=BMSValues();reading.voltage=voltage;reading.soc=Int(soc[0])
        if let cells=fields[4] {
            let b=BMSBytes(cells)
            guard stride(from:0,to:cells.count,by:2).allSatisfy({b.be16($0)<=6000||b.be16($0)==0xffff}) else { return [] }
            reading.cells=stride(from:0,to:cells.count,by:2).map { i in
                let raw=b.be16(i);return raw>0&&raw<=6000 ? Double(raw)/1000:nil
            }
        }
        if let count=fields[3] {
            let slots=count.count==1 ? Int(count[0]):BMSBytes(count).be16(0)
            guard (1...64).contains(slots) else { return [] }
            if slots>reading.cells.count { reading.cells += [Double?](repeating:nil,count:slots-reading.cells.count) }
        }
        for tag in [13,15] {
            if let b=fields[tag],abs(BMSBytes(b).bi32(0))>10_000_000 { return [] }
        }
        if let charge=fields[13],let discharge=fields[15] {
            reading.current=Double(BMSBytes(discharge).bi32(0)-BMSBytes(charge).bi32(0))/1000
        }
        for tag in 27...31 {
            if let b=fields[tag] {
                let raw=BMSBytes(b).bi16(0)
                if raw == -27300 || raw == 30000 { continue }
                guard (-10000...20000).contains(raw) else { return [] }
                if tag==27 { reading.mos=Double(raw)/100 } else { reading.temperatures.append(Double(raw)/100) }
            }
        }
        for tag in [36,37] {
            if let b=fields[tag] {
                let raw=BMSBytes(b).bi32(0)
                guard (0...10_000_000).contains(raw),tag != 36 || raw>0 else { return [] }
                if tag==36 { reading.capacity=Double(raw)/1000 } else { reading.remaining=Double(raw)/1000 }
            }
        }
        guard reading.current != nil || reading.capacity != nil || reading.remaining != nil || reading.mos != nil || !reading.temperatures.isEmpty || reading.cells.contains(where:{$0 != nil}) else { return [] }
        reading.details=["协议":"明唐 E1 TLV（总压倍率待实物确认）","帧校验":"结构与字段边界检查；协议无已确认 CRC"]
        for tag in [17,19,21,26] {
            if let raw=fields[tag] { reading.details["原始字段 \(tag)"]=raw.map{String(format:"%02X",$0)}.joined() }
        }
        if let balance=fields[24] { guard balance[0]<=1 else {return []};reading.details["均衡"]=balance[0]==1 ? "开":"关" }
        values=reading;complete(now:now);nextAt=now+0.5
        return [reading.reading(.mingtang)]
    }

}
