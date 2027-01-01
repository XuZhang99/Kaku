//
//  File.swift
//
//
//  Created by Miguel de Icaza on 4/15/20.
//
import Foundation

extension NSAttributedString.Key {
    static let fullBackgroundColor: NSAttributedString.Key = .init("SwiftTerm_fullBackgroundColor") // Optional UIColor for the background
    static let selectionBackgroundColor: NSAttributedString.Key = .init("SwiftTerm_selectionBackgroundColor") // Optional UIColor for the background
}

extension NSMutableAttributedString {
    func removeAttribute(_ attributeKey: NSAttributedString.Key) {
        self.removeAttribute(attributeKey, range: NSRange(location: 0, length: length))
    }
}

extension NSRange {
    var isEmpty: Bool {
        location == NSNotFound && length == 0
    }

    static var empty: NSRange {
        NSRange(location: NSNotFound, length: 0)
    }
}
