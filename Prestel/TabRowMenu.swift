import AppKit

extension TabRowHitNSView {
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if isFolder {
            addRenameItem(to: menu)
            if onDeleteFolder != nil {
                let deleteItem = NSMenuItem(title: "Remove Folder", action: #selector(deleteFolderFromMenu(_:)), keyEquivalent: "")
                deleteItem.target = self
                menu.addItem(deleteItem)
            }
            return menu
        }

        if onSplitWithActive != nil {
            let splitItem = NSMenuItem(
                title: "Split with Active",
                action: #selector(splitWithActiveFromMenu(_:)),
                keyEquivalent: ""
            )
            splitItem.target = self
            splitItem.isEnabled = splitWithActiveEnabled
            menu.addItem(splitItem)
        }

        if onUnsplit != nil {
            let unsplitItem = NSMenuItem(
                title: "Unsplit Tabs",
                action: #selector(unsplitFromMenu(_:)),
                keyEquivalent: ""
            )
            unsplitItem.target = self
            unsplitItem.isEnabled = true
            menu.addItem(unsplitItem)
        }

        menu.addItem(.separator())
        addRenameItem(to: menu)
        if onNewFolder != nil {
            let newFolder = NSMenuItem(title: "New Folder", action: #selector(newFolderFromMenu(_:)), keyEquivalent: "")
            newFolder.target = self
            menu.addItem(newFolder)
        }
        if !folderDestinations.isEmpty {
            let submenu = NSMenu()
            for (index, destination) in folderDestinations.enumerated() {
                let item = NSMenuItem(title: destination.title, action: #selector(addToFolderFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.tag = index
                submenu.addItem(item)
            }
            let addItem = NSMenuItem(title: "Add to Folder", action: nil, keyEquivalent: "")
            addItem.submenu = submenu
            menu.addItem(addItem)
        }
        if onRemoveFromFolder != nil {
            let removeItem = NSMenuItem(title: "Remove from Folder", action: #selector(removeFromFolderFromMenu(_:)), keyEquivalent: "")
            removeItem.target = self
            menu.addItem(removeItem)
        }
        menu.addItem(.separator())
        if onArchive != nil {
            let archiveItem = NSMenuItem(title: "Settle", action: #selector(archiveFromMenu(_:)), keyEquivalent: "")
            archiveItem.target = self
            archiveItem.isEnabled = true
            menu.addItem(archiveItem)
        }
        if onReopen != nil {
            let reopenItem = NSMenuItem(title: "Reopen Tab", action: #selector(reopenFromMenu(_:)), keyEquivalent: "")
            reopenItem.target = self
            reopenItem.isEnabled = true
            menu.addItem(reopenItem)
        }
        let closeItem = NSMenuItem(title: "Close Tab", action: #selector(closeFromMenu(_:)), keyEquivalent: "")
        closeItem.target = self
        closeItem.isEnabled = true
        menu.addItem(closeItem)
        return menu
    }

    private func addRenameItem(to menu: NSMenu) {
        let renameItem = NSMenuItem(title: "Rename Tab", action: #selector(renameFromMenu(_:)), keyEquivalent: "")
        renameItem.target = self
        menu.addItem(renameItem)
    }

    @objc private func closeFromMenu(_ sender: Any?) {
        onClose?()
    }

    @objc private func archiveFromMenu(_ sender: Any?) {
        onArchive?()
    }

    @objc private func reopenFromMenu(_ sender: Any?) {
        onReopen?()
    }

    @objc private func renameFromMenu(_ sender: Any?) {
        onRename?()
    }

    @objc private func newFolderFromMenu(_ sender: Any?) {
        onNewFolder?()
    }

    @objc private func removeFromFolderFromMenu(_ sender: Any?) {
        onRemoveFromFolder?()
    }

    @objc private func deleteFolderFromMenu(_ sender: Any?) {
        onDeleteFolder?()
    }

    @objc private func addToFolderFromMenu(_ sender: NSMenuItem) {
        let index = sender.tag
        guard folderDestinations.indices.contains(index) else { return }
        folderDestinations[index].handler()
    }

    @objc private func splitWithActiveFromMenu(_ sender: Any?) {
        onSplitWithActive?()
    }

    @objc private func unsplitFromMenu(_ sender: Any?) {
        onUnsplit?()
    }
}
