import Foundation

// MARK: - Stack-Based Esoteric Language ("GRAV")

enum Op: CustomStringConvertible {
    case pushInt(Int)
    case pushStr(String)
    case dup
    case drop
    case swap
    case add
    case sub
    case gravShift(Int)     // Shifts current gravity register by delta
    case enterDepth(Int)    // Records nesting depth and updates gravity
    case leaveDepth(Int)
    case spawnMonster       // Pops (name, hp, atk) and spawns monster under current gravity
    case addLoot(Int)       // Pops loot value and adds to room/player pool
    case halt

    var description: String {
        switch self {
        case .pushInt(let v): return "PUSH \(v)"
        case .pushStr(let s): return "PUSH \"\(s)\""
        case .dup: return "DUP"
        case .drop: return "DROP"
        case .swap: return "SWAP"
        case .add: return "ADD"
        case .sub: return "SUB"
        case .gravShift(let d): return "GRAV \(d >= 0 ? "+\(d)" : "\(d)")"
        case .enterDepth(let d): return "DEPTH_IN(\(d))"
        case .leaveDepth(let d): return "DEPTH_OUT(\(d))"
        case .spawnMonster: return "SPAWN"
        case .addLoot(let v): return "LOOT +\(v)"
        case .halt: return "HALT"
        }
    }
}

enum StackVal: CustomStringConvertible {
    case int(Int)
    case str(String)

    var description: String {
        switch self {
        case .int(let i): return "\(i)"
        case .str(let s): return "\"\(s)\""
        }
    }
}

// MARK: - Dungeon World Model

struct Monster {
    let name: String
    var hp: Int
    let atk: Int
    let depth: Int
    let gravity: Int
}

struct Room {
    let id: Int
    let depth: Int
    let gravity: Int
    var monsters: [Monster]
    var loot: Int
}

// MARK: - Compiler: JSON -> GRAV Stack Bytecode

final class GravCompiler {
    private var program: [Op] = []
    private var roomCounter = 0

    func compile(jsonObject: Any) -> [Op] {
        program = []
        roomCounter = 0
        program.append(.pushInt(0)) // Initial gravity baseline
        emitNode(jsonObject, depth: 0)
        program.append(.halt)
        return program
    }

    private func emitNode(_ node: Any, depth: Int) {
        if let dict = node as? [String: Any] {
            roomCounter += 1
            let delta = (roomCounter % 2 == 0) ? 1 : -1
            program.append(.enterDepth(depth))
            program.append(.gravShift(delta))

            for key in dict.keys.sorted() {
                let val = dict[key] as Any
                let weight = numericWeight(of: val, key: key, depth: depth)
                let hp = max(8, key.count * 4 + depth * 5 + weight)
                let atk = max(2, (key.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 7) + depth + abs(delta))

                // Stack protocol for SPAWN: push atk, push hp, push name, then SPAWN
                program.append(.pushInt(atk))
                program.append(.pushInt(hp))
                program.append(.pushStr(key))
                program.append(.spawnMonster)

                // Recurse into nested structures so deeper nesting shifts gravity further
                if val is [String: Any] || val is [Any] {
                    emitNode(val, depth: depth + 1)
                } else if let num = val as? NSNumber {
                    let loot = max(1, abs(num.intValue))
                    program.append(.pushInt(loot))
                    program.append(.addLoot(loot))
                } else if let str = val as? String {
                    program.append(.pushInt(max(1, str.count * 2)))
                    program.append(.addLoot(max(1, str.count * 2)))
                }
            }

            program.append(.leaveDepth(depth))
            program.append(.gravShift(-delta))
        } else if let arr = node as? [Any] {
            program.append(.enterDepth(depth))
            program.append(.gravShift(2))
            for (idx, item) in arr.enumerated() {
                let label = "Shard_\(depth)_\(idx)"
                let hp = 10 + depth * 4 + idx * 2
                let atk = 3 + depth
                program.append(.pushInt(atk))
                program.append(.pushInt(hp))
                program.append(.pushStr(label))
                program.append(.spawnMonster)
                emitNode(item, depth: depth + 1)
            }
            program.append(.leaveDepth(depth))
            program.append(.gravShift(-2))
        }
    }

    private func numericWeight(of val: Any, key: String, depth: Int) -> Int {
        if let n = val as? NSNumber { return abs(n.intValue) % 20 }
        if let s = val as? String { return s.count % 15 }
        if let d = val as? [String: Any] { return d.count * 3 + depth }
        if let a = val as? [Any] { return a.count * 2 + depth }
        return key.count
    }
}

// MARK: - Virtual Machine: Executes GRAV Bytecode into Playable Rooms

final class GravVM {
    private var stack: [StackVal] = []
    private var gravity = 0
    private var currentDepth = 0
    private var rooms: [Room] = []
    private var activeRoomIndex = 0

    func execute(_ ops: [Op]) -> [Room] {
        stack = []
        gravity = 0
        currentDepth = 0
        rooms = [Room(id: 0, depth: 0, gravity: 0, monsters: [], loot: 0)]
        activeRoomIndex = 0

        for op in ops {
            switch op {
            case .pushInt(let v):
                stack.append(.int(v))
            case .pushStr(let s):
                stack.append(.str(s))
            case .dup:
                if let top = stack.last { stack.append(top) }
            case .drop:
                _ = stack.popLast()
            case .swap:
                if stack.count >= 2 {
                    let b = stack.removeLast()
                    let a = stack.removeLast()
                    stack.append(b)
                    stack.append(a)
                }
            case .add:
                if case .int(let b) = stack.popLast(), case .int(let a) = stack.popLast() {
                    stack.append(.int(a + b))
                }
            case .sub:
                if case .int(let b) = stack.popLast(), case .int(let a) = stack.popLast() {
                    stack.append(.int(a - b))
                }
            case .gravShift(let delta):
                gravity += delta
                ensureRoom(depth: currentDepth, gravity: gravity)
            case .enterDepth(let d):
                currentDepth = d + 1
                ensureRoom(depth: currentDepth, gravity: gravity)
            case .leaveDepth(let d):
                currentDepth = max(0, d)
                ensureRoom(depth: currentDepth, gravity: gravity)
            case .spawnMonster:
                guard case .str(let name) = stack.popLast(),
                      case .int(let hp) = stack.popLast(),
                      case .int(let atk) = stack.popLast() else { break }
                let m = Monster(name: name, hp: hp, atk: atk, depth: currentDepth, gravity: gravity)
                rooms[activeRoomIndex].monsters.append(m)
            case .addLoot(let amount):
                _ = stack.popLast()
                rooms[activeRoomIndex].loot += max(1, amount)
            case .halt:
                break
            }
        }
        return rooms
    }

    private func ensureRoom(depth: Int, gravity: Int) {
        if let idx = rooms.firstIndex(where: { $0.depth == depth && $0.gravity == gravity }) {
            activeRoomIndex = idx
        } else {
            let newRoom = Room(id: rooms.count, depth: depth, gravity: gravity, monsters: [], loot: 0)
            rooms.append(newRoom)
            activeRoomIndex = rooms.count - 1
        }
    }
}

// MARK: - Playable Dungeon Crawler Loop

func playDungeon(rooms: inout [Room], bytecodeCount: Int) {
    var playerHP = 60
    var playerAtk = 10
    var score = 0
    var roomIdx = 0

    print("=== GRAV-STACK DUNGEON CRAWLER ===")
    print("Compiled \(bytecodeCount) esoteric stack instructions into \(rooms.count) gravity-shifted chambers.")
    print("Commands: [n]ext chamber, [p]rev chamber, [a]ttack monster, [h]eal (costs 10 loot), [q]uit")

    while playerHP > 0 {
        let room = rooms[roomIdx]
        print("\n--- Chamber \(room.id) | Depth: \(room.depth) | Gravity: \(room.gravity >= 0 ? "+\(room.gravity)" : "\(room.gravity)")G | Loot: \(room.loot) ---")
        print("Player HP: \(playerHP) | ATK: \(playerAtk) | Score: \(score)")

        if room.monsters.isEmpty {
            print("Chamber clear.")
        } else {
            for (i, m) in room.monsters.enumerated() {
                print("  [\(i)] \(m.name) (HP: \(m.hp), ATK: \(m.atk), \(m.gravity)G)")
            }
        }

        if rooms.allSatisfy({ $0.monsters.isEmpty }) {
            print("\nAll JSON monsters vanquished! Final Score: \(score)")
            return
        }

        print("> ", terminator: "")
        fflush(stdout)
        guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            // Non-interactive EOF: perform a clean single automated combat/move step and exit
            if !rooms[roomIdx].monsters.isEmpty {
                resolveAttack(roomIdx: &roomIdx, rooms: &rooms, playerHP: &playerHP, playerAtk: &playerAtk, score: &score)
            }
            return
        }

        switch line {
        case "q", "quit":
            print("Exiting dungeon. Final Score: \(score)")
            return
        case "n", "next":
            if !rooms[roomIdx].monsters.isEmpty {
                let ambusher = rooms[roomIdx].monsters[0]
                let dmg = max(1, ambusher.atk + (ambusher.gravity / 2))
                playerHP -= dmg
                print("\(ambusher.name) strikes as you flee for \(dmg) damage!")
            }
            roomIdx = (roomIdx + 1) % rooms.count
        case "p", "prev":
            roomIdx = (roomIdx - 1 + rooms.count) % rooms.count
        case "h", "heal":
            if rooms[roomIdx].loot >= 10 {
                rooms[roomIdx].loot -= 10
                playerHP = min(80, playerHP + 20)
                print("Drank grav-elixir: +20 HP.")
            } else {
                print("Need at least 10 loot in this chamber to heal.")
            }
        case "a", "attack":
            if rooms[roomIdx].monsters.isEmpty {
                print("No monsters here.")
            } else {
                resolveAttack(roomIdx: &roomIdx, rooms: &rooms, playerHP: &playerHP, playerAtk: &playerAtk, score: &score)
            }
        default:
            print("Unknown command. Use n, p, a, h, or q.")
        }
    }

    print("\nYou fell in the gravity well! Final Score: \(score)")
}

func resolveAttack(roomIdx: inout Int, rooms: inout [Room], playerHP: inout Int, playerAtk: inout Int, score: inout Int) {
    let gravBonus = rooms[roomIdx].gravity
    let dealt = max(1, playerAtk + gravBonus)
    rooms[roomIdx].monsters[0].hp -= dealt
    print("You hit \(rooms[roomIdx].monsters[0].name) for \(dealt) damage (ATK \(playerAtk) + grav \(gravBonus)).")

    if rooms[roomIdx].monsters[0].hp <= 0 {
        let defeated = rooms[roomIdx].monsters.removeFirst()
        let gained = defeated.atk * 10 + abs(defeated.gravity) * 5
        score += gained
        playerAtk += 1
        print("\(defeated.name) defeated! +\(gained) score, +1 ATK.")
    } else {
        let foe = rooms[roomIdx].monsters[0]
        let taken = max(1, foe.atk - (gravBonus > 0 ? gravBonus / 2 : 0))
        playerHP -= taken
        print("\(foe.name) hits back for \(taken) damage!")
    }
}

// MARK: - Entry Point (Accepts file path arg or uses default sample JSON)

func loadJSONData() -> Data {
    if CommandLine.arguments.count > 1 {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        if let data = try? Data(contentsOf: url) {
            return data
        }
    }
    let sample = """
    {
      "dungeon_gate": {
        "iron_golem": 12,
        "shadow_wisp": {
          "abyss_leech": 8,
          "void_stalker": [1, 2]
        }
      },
      "sunken_vault": {
        "mimic_chest": 25
      }
    }
    """
    return Data(sample.utf8)
}

let rawData = loadJSONData()
let parsed = (try? JSONSerialization.jsonObject(with: rawData)) ?? ["wraith": 10]
let compiler = GravCompiler()
let bytecode = compiler.compile(jsonObject: parsed)
let vm = GravVM()
var dungeonRooms = vm.execute(bytecode)
playDungeon(rooms: &dungeonRooms, bytecodeCount: bytecode.count)