package br.com.ecommerce.pagamento.controller;

import br.com.ecommerce.pagamento.model.PagamentoRequest;
import br.com.ecommerce.pagamento.model.PagamentoResponse;
import br.com.ecommerce.pagamento.service.PagamentoService;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/pagamentos")
@RequiredArgsConstructor
public class PagamentoController {

    private final PagamentoService pagamentoService;

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public PagamentoResponse processar(@Valid @RequestBody PagamentoRequest request) {
        return pagamentoService.processar(request);
    }

    @GetMapping("/{transacaoId}")
    public PagamentoResponse buscar(@PathVariable String transacaoId) {
        return pagamentoService.buscar(transacaoId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Transação " + transacaoId + " não encontrada"));
    }
}
