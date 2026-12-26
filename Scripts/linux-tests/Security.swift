// Lets SecretStore.swift compile. There is no Keychain here: every call fails, and the tests use memory.
public typealias OSStatus = Int32
public typealias CFString = String
public typealias CFDictionary = [String: Any]
public typealias CFTypeRef = Any

public let errSecSuccess: OSStatus = 0, errSecUnimplemented: OSStatus = -4, errSecItemNotFound: OSStatus = -25300
public let kSecClass = "class", kSecClassGenericPassword = "genp", kSecAttrService = "svce", kSecAttrAccount = "acct"
public let kSecValueData = "v_Data", kSecReturnData = "r_Data"
public let kSecAttrAccessible = "pdmn", kSecAttrAccessibleWhenUnlockedThisDeviceOnly = "aku"

public func SecCopyErrorMessageString(_ status: OSStatus, _ reserved: UnsafeMutableRawPointer?) -> CFString? { nil }
public func SecItemAdd(_ item: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus { errSecUnimplemented }
public func SecItemCopyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus { errSecUnimplemented }
public func SecItemDelete(_ query: CFDictionary) -> OSStatus { errSecUnimplemented }
