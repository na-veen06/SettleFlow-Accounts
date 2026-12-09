// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

contract MockInvoicePayment {
    struct Invoice {
        address merchant;
        uint256 amount;
        uint256 dueDate;
    }

    uint256 public invoiceCount;

    bool public shouldRevert;

    mapping(uint256 => Invoice) public invoices;

    error InvoiceCreationFailed();

    function setShouldRevert(bool value) external {
        shouldRevert = value;
    }

    function createInvoice(uint256 amount, uint256 dueDate) external returns (uint256 invoiceId) {
        if (shouldRevert) {
            revert InvoiceCreationFailed();
        }

        invoiceId = ++invoiceCount;

        invoices[invoiceId] = Invoice({merchant: msg.sender, amount: amount, dueDate: dueDate});
    }
}
