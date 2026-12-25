import SwiftUI
import PhotosUI

struct EditProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: ProfileModel
    var actionsDisabled: Bool = false
    var onDeleteAccount: (() -> Void)?

    @State private var tempUsername: String = ""
    @State private var showingChangeEmail = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    /// Lives and ends with this sheet, so closing it without saving drops the photo.
    @State private var pickedPhoto: UIImage?
    @State private var isLoadingPhoto = false
    @State private var showingDeleteConfirmation = false
    @State private var showingRemovePhotoConfirmation = false
    @State private var isSaving = false
    
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "profile.edit.usernamePlaceholder"), text: $tempUsername)
                        .textContentType(.username)
                        .autocapitalization(.none)
                        .accessibilityLabel(String(localized: "profile.edit.usernameAccessibility"))
                        .dynamicTypeSize(.large ... .accessibility5)
                    
                    // A guest has no email to change.
                    if !model.email.isEmpty {
                        HStack {
                            Text(model.email)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(String(localized: "profile.edit.emailAccessibility"))
                                .accessibilityValue(model.email)
                            Spacer()
                            Button(String(localized: "profile.emailChange.button")) {
                                showingChangeEmail = true
                            }
                            .buttonStyle(.borderless)
                            .disabled(actionsDisabled || isSaving)
                            .accessibilityIdentifier("profile-edit-change-email-button")
                        }
                        .dynamicTypeSize(.large ... .accessibility5)
                    }
                } footer: {
                    if let pendingEmail = model.emailChange.pendingEmail {
                        Text(String(
                            format: String(localized: "profile.emailChange.pending"),
                            locale: AppLocalization.currentLocale,
                            pendingEmail
                        ))
                        .accessibilityIdentifier("profile-edit-email-pending")
                    }
                }
                
                Section {
                    Button {
                        model.showingImagePicker = true
                    } label: {
                        HStack {
                            Text(String(localized: "profile.edit.changePhoto"))
                            Spacer()
                            Image(systemName: "camera.fill")
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    // A photo picked during a removal would be dropped when the removal ends.
                    .disabled(model.isRemovingPhoto)
                    .accessibilityLabel(String(localized: "profile.edit.changePhotoAccessibility"))
                    .accessibilityHint(String(localized: "profile.edit.changePhotoHint"))

                    if model.hasProfilePhoto {
                        Button(role: .destructive) {
                            showingRemovePhotoConfirmation = true
                        } label: {
                            HStack {
                                Text(String(localized: "profile.edit.removePhoto"))
                                Spacer()
                                Image(systemName: "trash")
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .disabled(actionsDisabled || model.isLoading || model.isRemovingPhoto || isSaving)
                        .accessibilityIdentifier("profile-edit-remove-photo-button")
                        .confirmationDialog(
                            String(localized: "profile.edit.removePhotoTitle"),
                            isPresented: $showingRemovePhotoConfirmation,
                            titleVisibility: .visible
                        ) {
                            Button(String(localized: "profile.edit.removePhotoConfirm"), role: .destructive) {
                                Task {
                                    await model.removeProfilePhoto()
                                    // Save must not bring back a photo picked before the removal.
                                    if !model.hasProfilePhoto {
                                        pickedPhoto = nil
                                        selectedPhotoItem = nil
                                    }
                                }
                            }
                            Button(String(localized: "common.cancel"), role: .cancel) {}
                        } message: {
                            Text(String(localized: "profile.edit.removePhotoMessage"))
                        }
                    }
                }

                if onDeleteAccount != nil {
                    Section {
                        Button(role: .destructive) {
                            showingDeleteConfirmation = true
                        } label: {
                            HStack {
                                Text(String(localized: "profile.settings.deleteAccount"))
                                Spacer()
                                Image(systemName: "trash")
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .disabled(actionsDisabled)
                    }
                }
            }
            .navigationTitle(String(localized: "profile.edit.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SimulatorSafeSheetDismissButton {
                        Label(String(localized: "common.close"), systemImage: "xmark")
                            .labelStyle(.iconOnly)
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(String(localized: "profile.edit.cancelAccessibility"))
                }
                
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            isSaving = true
                            defer { isSaving = false }
                            guard await model.saveEdits(username: tempUsername, photo: pickedPhoto) else { return }
                            dismiss()
                        }
                    } label: {
                        Label(String(localized: "common.save"), systemImage: "checkmark")
                            .labelStyle(.iconOnly)
                    }
                    // An upload and a delete must not race on the same Storage path. A save before the
                    // picked photo is ready would close the sheet without it.
                    .disabled(model.isRemovingPhoto || isSaving || isLoadingPhoto)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(String(localized: "profile.edit.saveAccessibility"))
                }
            }
            .onAppear {
                tempUsername = model.username
            }
            .sheet(isPresented: $showingChangeEmail) {
                ChangeEmailSheetView(store: model.emailChange, currentEmail: model.email)
            }
            .photosPicker(isPresented: $model.showingImagePicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: selectedPhotoItem) { _, newItem in
                pickedPhoto = nil
                isLoadingPhoto = newItem != nil
                guard let newItem else { return }
                Task {
                    // A newer pick or a removal replaces this one; only the current pick counts.
                    defer {
                        if selectedPhotoItem == newItem { isLoadingPhoto = false }
                    }
                    guard let data = try? await newItem.loadTransferable(type: Data.self) else { return }
                    // Downsample at ingestion so the form never holds a full-resolution bitmap:
                    // this image is uploaded at 800 px and shown in a 100 pt circle.
                    let image = await Task.detached(priority: .userInitiated) {
                        DownsampledImageDecoder.image(from: data)
                    }.value
                    if let image, selectedPhotoItem == newItem {
                        pickedPhoto = image
                    }
                }
            }
            .alert(String(localized: "common.error.title"), isPresented: $model.showingAlert) {
                Button(String(localized: "common.ok"), role: .cancel) { }
            } message: {
                Text(model.alertMessage)
            }
            .confirmationDialog(String(localized: "profile.deleteAccount.title"), isPresented: $showingDeleteConfirmation, titleVisibility: .visible) {
                Button(String(localized: "profile.deleteAccount.confirm"), role: .destructive) {
                    onDeleteAccount?()
                }
                Button(String(localized: "common.cancel"), role: .cancel) {}
            } message: {
                Text(String(localized: "profile.deleteAccount.message"))
            }
        }
    }
}

#Preview {
    EditProfileView(model: ProfileModel(userId: "preview"))
}
